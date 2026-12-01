"""Model-free check of the way to the family's PC (Part 18): a canvas script
reads and writes notes on the Host with sg.http, a web page reads a shared
counter and a photo through host://, "another device" (this script) changes
the Host and the canvas follows, paths that leave the Host are refused, and
a Host that is off answers status 0. Window pictures and host.json go under
work/logs/<name>/.

python3 host_server.py 8820 &
HOST_URL=http://127.0.0.1:8820 NO_SPIRIT=1 CONTROL_PORT=8813 mise run run
python3 host_check.py [name] [port] [host port]
"""

import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request

NAME = sys.argv[1] if len(sys.argv) > 1 else "macos"
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8813
HPORT = int(sys.argv[3]) if len(sys.argv) > 3 else 8820
B = f"http://127.0.0.1:{PORT}"
H = f"http://127.0.0.1:{HPORT}"
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "work", "logs", NAME)
PROC = '(first process whose bundle identifier is "dev.kiarina.labs.spiritCanvas")'


def req(url, body=None, method=None):
    data = None if body is None else json.dumps(body, ensure_ascii=False).encode()
    r = urllib.request.Request(url, data=data, method=method or ("POST" if data is not None else "GET"))
    if data is not None:
        r.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(r, timeout=60) as res:
        return json.loads(res.read())


def tool(name, args):
    r = req(B + "/tool?" + urllib.parse.urlencode({"name": name}), args)
    print(name, "→", r["text"][:160], flush=True)
    return r["text"]


def state():
    return req(B + "/state")["behaviors"]["state"]


def wait_state(key, pred, timeout=10):
    t0 = time.time()
    while time.time() - t0 < timeout:
        v = state().get(key)
        if pred(v):
            return v
        time.sleep(0.2)
    return state().get(key)


def shot(label):
    path = os.path.join(OUT, f"{label}.png")
    wid = subprocess.run(["swift", os.path.join(HERE, "tools", "window_id.swift")],
                         capture_output=True, text=True).stdout.strip()
    subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", path])
    print("picture", path, flush=True)


SCRIPT = r"""
function show() {
  sg.http('/notes').then(function (r) {
    if (!r.ok) { sg.set({ status: 'Host: ' + (r.error || r.status), last_ms: r.ms }); return; }
    var lines = r.json.notes.map(function (n) { return (n.done ? '☑ ' : '☐ ') + n.text + (n.by ? '（' + n.by + '）' : ''); });
    sg.set({ notes: lines.join('\n') || '（メモなし）', count: r.json.notes.length, last_ms: r.ms, status: 'Host: ok' });
  });
}
sg.on('press', 'add', function () {
  var n = (sg.get('count') || 0) + 1;
  sg.http('/notes', { body: { text: 'キャンバスから足したメモ ' + n, by: 'スマホ' } }, function (r) {
    sg.set('added', r.status);
    show();
  });
});
sg.on('press', 'pc', async function () {
  var r = await sg.http('/pc');
  sg.set('pc', r.ok ? ('PC の負荷 ' + r.json.load + '・空き ' + r.json.disk_free_gb + ' GB') : 'Host: ' + r.error);
});
sg.on('press', 'probe', function () {
  sg.http('https://example.com/', function (r) { sg.set('probe_scheme', r); });
  sg.http('//example.com/x', function (r) { sg.set('probe_netpath', r); });
  sg.http('/../../etc', function (r) { sg.set('probe_dots', r.status); });
});
show();
sg.every(2000, show);
"""

PAGE = """<!doctype html><html><head><meta charset="utf-8"><style>
body{margin:0;font:18px system-ui;background:#10243a;color:#fff;display:flex;flex-direction:column;align-items:center;gap:10px;padding:14px}
img{width:70%;border-radius:12px}button{font-size:20px;padding:8px 18px;border-radius:10px;border:0}
</style></head><body>
<div>家のみんなのカウンター</div><div id="v" style="font-size:44px">…</div>
<button id="b">＋1</button>
<img src="host://photos/miineko1_1254x1254_159kb.jpg">
<script>
async function load(){const r=await fetch('host://kv/counter');const v=r.ok?(await r.json()).value:0;
 document.getElementById('v').textContent=v;sg.setState({counter:v});}
document.getElementById('b').addEventListener('pointerdown',async()=>{const r=await fetch('host://kv/counter');
 const v=r.ok?(await r.json()).value:0;await fetch('host://kv/counter',{method:'PUT',headers:{'Content-Type':'application/json'},body:JSON.stringify({value:v+1})});load();});
window.outside=async(u)=>{try{const r=await fetch(u);window.__out='reached '+r.status}catch(e){window.__out='blocked '+e}};
load();setInterval(load,2000);
</script></body></html>"""


def web_state():
    v = json.loads(tool("canvas_view", {"image": False}))
    return (v.get("web") or {}).get("page", {}).get("state")


def main():
    os.makedirs(OUT, exist_ok=True)
    for prop, v in (("position", "{120, 60}"), ("size", "{1180, 800}")):
        subprocess.run(["osascript", "-e", f"tell application \"System Events\" to tell {PROC} to "
                        f"set {prop} of window 1 to {v}"])
    out = {}
    req(H + "/notes", {"text": "牛乳を買う", "by": "PC"})
    req(H + "/kv/counter", {"value": 3}, "PUT")
    tool("canvas_clear", {"background": "#F4EFE6"})
    tool("canvas_put", {"elements": [
        {"id": "title", "type": "text", "x": "3%", "y": "3%", "w": "50%", "h": "8%", "text": "家の PC のメモ",
         "size": 30, "weight": "bold", "color": "#3A2A1A"},
        {"id": "notes", "type": "text", "x": "3%", "y": "13%", "w": "50%", "h": "52%", "text": "{{notes}}",
         "size": 22, "color": "#3A2A1A"},
        {"id": "status", "type": "text", "x": "3%", "y": "66%", "w": "50%", "h": "6%",
         "text": "{{status}}（{{last_ms}} ms）", "size": 16, "color": "#7A6A5A"},
        {"id": "pcinfo", "type": "text", "x": "3%", "y": "73%", "w": "50%", "h": "6%", "text": "{{pc}}",
         "size": 18, "color": "#3A2A1A"},
        {"id": "add", "type": "button", "x": "3%", "y": "82%", "w": "22%", "h": "10%", "label": "メモを足す"},
        {"id": "pc", "type": "button", "x": "28%", "y": "82%", "w": "22%", "h": "10%", "label": "PC の様子"},
        {"id": "page", "type": "web", "x": "56%", "y": "3%", "w": "41%", "h": "94%", "html": PAGE},
    ]})
    tool("canvas_script", {"id": "home", "code": SCRIPT})
    out["first_read"] = wait_state("count", lambda v: v == 1)
    out["counter_first"] = None
    t0 = time.time()
    while time.time() - t0 < 10 and out["counter_first"] is None:
        out["counter_first"] = (web_state() or {}).get("counter")
        time.sleep(0.5)
    time.sleep(1)
    shot("host-1-first")
    # The canvas writes to the Host.
    req(B + "/event?" + urllib.parse.urlencode({"kind": "press", "id": "add"}), {})
    out["added_status"] = wait_state("added", lambda v: v is not None)
    out["notes_on_host"] = [n["text"] for n in req(H + "/notes")["notes"]]
    req(B + "/event?" + urllib.parse.urlencode({"kind": "press", "id": "pc"}), {})
    out["pc"] = wait_state("pc", lambda v: v)
    # The page writes too (its button).
    tool("canvas_web_eval", {"id": "page", "js": "document.getElementById('b').dispatchEvent(new Event('pointerdown')); 1"})
    time.sleep(1.5)
    out["counter_after_page_tap"] = req(H + "/kv/counter")["value"]
    # Another device changes the Host; the canvas follows on its own.
    t0 = time.time()
    req(H + "/notes", {"text": "PC で足したメモ（別の端末）", "by": "PC"})
    req(H + "/kv/counter", {"value": 10}, "PUT")
    out["count_after_other_device"] = wait_state("count", lambda v: v == 3)
    out["followed_in_s"] = round(time.time() - t0, 1)
    tt = time.time()
    while time.time() - tt < 6 and (web_state() or {}).get("counter") != 10:
        time.sleep(0.3)
    out["page_counter_after_other_device"] = (web_state() or {}).get("counter")
    time.sleep(0.5)
    shot("host-2-followed")
    # Times: what the script saw.
    ms = []
    for _ in range(10):
        before = state().get("last_ms")
        time.sleep(2.1)
        ms.append(state().get("last_ms"))
    out["sg_http_ms_samples"] = ms
    # Paths that leave the Host.
    req(B + "/event?" + urllib.parse.urlencode({"kind": "press", "id": "probe"}), {})
    time.sleep(1)
    st = state()
    out["probe_scheme"] = st.get("probe_scheme")
    out["probe_netpath"] = st.get("probe_netpath")
    out["probe_dots"] = st.get("probe_dots")
    # A page is not held to the Host: only CORS stops it (a site that
    # allows any origin is reached).
    for key, url in (("page_fetch_no_cors", "https://example.com/"),
                     ("page_fetch_cors", "https://api.github.com/zen")):
        tool("canvas_web_eval", {"id": "page", "js": f"window.__out = null; outside('{url}'); 1"})
        time.sleep(3)
        out[key] = tool("canvas_web_eval", {"id": "page", "js": "window.__out || 'pending'"})
    out["spirit_tool_root"] = json.loads(tool("host_http", {"path": "/"}))["status"]
    # The Host switched off (HOST_PID given): the canvas says so, then
    # comes back when it is on again.
    pid = os.environ.get("HOST_PID")
    if pid:
        subprocess.run(["kill", pid])
        out["host_off_status"] = wait_state("status", lambda v: v and v != "Host: ok", 8)
        time.sleep(0.5)
        shot("host-3-off")
    with open(os.path.join(OUT, "host.json"), "w") as f:
        json.dump(out, f, indent=1, ensure_ascii=False)
    print(json.dumps(out, ensure_ascii=False, indent=1), flush=True)


if __name__ == "__main__":
    main()
