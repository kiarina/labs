"""Model-free check of the WebRTC tunnel to the Host (Part 19), on any device
the control port reaches: the first request (opens the tunnel), 30 small
requests, a ~300 KB photo through host:// in a page, writes from a script,
another device's write followed, and the Host's peer restarted. Results go
to work/logs/<name>/tunnel.json.

python3 host_server.py 8820 &
uv run host_peer.py 8821 http://127.0.0.1:8820 &     (TURN: the env of spirits-garden-turn.env)
HOST_RTC=http://<this Mac>:8821 [HOST_RTC_RELAY=1] NO_SPIRIT=1 CONTROL_PORT=8813 mise run run
python3 tunnel_check.py <name> [port] [host port] [peer restart command]
"""

import json
import os
import statistics
import subprocess
import sys
import time
import urllib.parse
import urllib.request

NAME = sys.argv[1] if len(sys.argv) > 1 else "tunnel"
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8813
HPORT = int(sys.argv[3]) if len(sys.argv) > 3 else 8820
RESTART = sys.argv[4] if len(sys.argv) > 4 else None
B = f"http://127.0.0.1:{PORT}"
H = f"http://127.0.0.1:{HPORT}"
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "work", "logs", NAME)
PHOTO = "street_scene_1774x887_287kb.jpg"


def req(url, body=None, method=None, timeout=60):
    data = None if body is None else json.dumps(body, ensure_ascii=False).encode()
    r = urllib.request.Request(url, data=data, method=method or ("POST" if data is not None else "GET"))
    if data is not None:
        r.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(r, timeout=timeout) as res:
        return json.loads(res.read())


def tool(name, args):
    return req(B + "/tool?" + urllib.parse.urlencode({"name": name}), args)["text"]


def host_http(path, method="GET", body=None):
    t0 = time.time()
    a = {"path": path, "method": method}
    if body is not None:
        a["body"] = body
    r = json.loads(tool("host_http", a))
    r["wall_ms"] = round((time.time() - t0) * 1000)
    r.pop("json", None)
    r.pop("text", None)
    return r


def state():
    return req(B + "/state")


def web(js, wait=0.0):
    tool("canvas_web_eval", {"id": "p", "js": js})
    if wait:
        time.sleep(wait)


PAGE = """<!doctype html><html><head><meta charset="utf-8"></head>
<body style="margin:0;background:#222;color:#fff;font:16px system-ui">
<img id="img" style="width:100%%"><div id="t"></div>
<script>
window.photo = async (n) => {
  const out = [];
  for (let i = 0; i < n; i++) {
    const t0 = performance.now();
    const r = await fetch('host://photos/%s?i=' + i + '&t=' + Date.now(), {cache: 'no-store'});
    const b = await r.blob();
    out.push({status: r.status, bytes: b.size, ms: Math.round(performance.now() - t0)});
    if (i === 0) document.getElementById('img').src = URL.createObjectURL(b);
  }
  window.photoOut = out;
};
</script></body></html>""" % PHOTO

SCRIPT = r"""
sg.on('press', 'write', async function () {
  var times = [];
  for (var i = 0; i < 10; i++) {
    var r = await sg.http('/kv/tunnel-' + i, { method: 'PUT', body: { value: i } });
    times.push(r.ok ? r.ms : -r.status);
  }
  sg.set('writes', times);
});
sg.every(1000, function () {
  sg.http('/kv/other').then(function (r) { if (r.ok) sg.set('other', r.json.value); });
});
"""


def main():
    os.makedirs(OUT, exist_ok=True)
    out = {"device_port": PORT}
    # 1. The first request opens the tunnel.
    out["first"] = host_http("/pc")
    out["link"] = state().get("host")
    # 2. Small requests, one after another.
    small = [host_http("/pc") for _ in range(30)]
    ms = [r["ms"] for r in small if r["ok"]]
    out["small"] = {"ok": len(ms), "of": len(small), "median_ms": statistics.median(ms) if ms else None,
                    "p90_ms": sorted(ms)[int(len(ms) * 0.9) - 1] if ms else None,
                    "min_ms": min(ms) if ms else None, "max_ms": max(ms) if ms else None}
    # 3. A photo (~300 KB) through host:// in a page, 5 times.
    tool("canvas_clear", {"background": "#202020"})
    tool("canvas_put", {"elements": [
        {"id": "p", "type": "web", "x": 0, "y": 0, "w": "100%", "h": "70%", "html": PAGE},
        {"id": "write", "type": "button", "x": "5%", "y": "78%", "w": "40%", "h": "15%", "label": "write"},
        {"id": "o", "type": "text", "x": "50%", "y": "78%", "w": "45%", "h": "15%", "text": "other: {{other}}",
         "size": 22, "color": "#FFFFFF"}]})
    tool("canvas_script", {"id": "tunnel", "code": SCRIPT})
    time.sleep(2)
    web("window.photoOut = null; photo(5); 1")
    t0 = time.time()
    photo = None
    while time.time() - t0 < 60:
        photo = json.loads(tool("canvas_web_eval", {"id": "p", "js": "window.photoOut"}) or "null")
        if photo:
            break
        time.sleep(0.5)
    out["photo"] = photo
    # 4. Writes from a script.
    req(B + "/event?" + urllib.parse.urlencode({"kind": "press", "id": "write"}), {})
    t0 = time.time()
    while time.time() - t0 < 30 and not state()["behaviors"]["state"].get("writes"):
        time.sleep(0.3)
    out["writes_ms"] = state()["behaviors"]["state"].get("writes")
    # 5. Another device writes on the Host; the canvas reads it every second.
    mark = int(time.time())
    req(H + "/kv/other", {"value": mark}, "PUT")
    t0 = time.time()
    while time.time() - t0 < 10 and state()["behaviors"]["state"].get("other") != mark:
        time.sleep(0.1)
    out["other_followed_s"] = round(time.time() - t0, 1)
    req(B + "/snapshot?name=" + urllib.parse.quote(NAME + "/tunnel"), {})
    # 6. The Host's peer restarted: how the next requests fare.
    if RESTART:
        subprocess.run(RESTART, shell=True)
        time.sleep(3)
        t0 = time.time()
        tries = []
        while time.time() - t0 < 60:
            r = host_http("/pc")
            tries.append({"at_s": round(time.time() - t0, 1), "ok": r["ok"], "ms": r["ms"],
                          "error": r.get("error", "")[:80]})
            if r["ok"]:
                break
        out["after_restart"] = tries
        out["link_after_restart"] = state().get("host")
    with open(os.path.join(OUT, "tunnel.json"), "w") as f:
        json.dump(out, f, indent=1, ensure_ascii=False)
    print(json.dumps(out, ensure_ascii=False, indent=1), flush=True)


if __name__ == "__main__":
    main()
