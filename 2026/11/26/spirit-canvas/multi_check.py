"""Model-free check of the Host pushing changes (Part 20): several devices
show the same vote screen, presses go to the Host (POST /kv/board/add),
and every device draws from the Host's pushed value (sg.on('host') in a
script, sg.onHost in a page). Measures, from the Host's clock, the time from
a change to each device's ack; checks that presses made together all count
and every screen ends on the same numbers; the spirit's tool writes too;
and the Host's peer restarts while the board changes. Results go to
work/logs/<name>/multi.json.

python3 multi_check.py <name> <host port> <device>:<control port> ... [--restart "<cmd>"]
"""

import json
import os
import statistics
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request

ARGS = sys.argv[1:]
RESTART = None
if "--restart" in ARGS:
    i = ARGS.index("--restart")
    RESTART = ARGS[i + 1]
    ARGS = ARGS[:i] + ARGS[i + 2:]
NAME, HPORT = ARGS[0], int(ARGS[1])
DEVICES = [(d.split(":")[0], int(d.split(":")[1])) for d in ARGS[2:]]
H = f"http://127.0.0.1:{HPORT}"
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "work", "logs", NAME)


def req(url, body=None, method=None, timeout=60):
    data = None if body is None else json.dumps(body, ensure_ascii=False).encode()
    r = urllib.request.Request(url, data=data, method=method or ("POST" if data is not None else "GET"))
    if data is not None:
        r.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(r, timeout=timeout) as res:
        return json.loads(res.read())


def tool(port, name, args):
    return req(f"http://127.0.0.1:{port}/tool?" + urllib.parse.urlencode({"name": name}), args)["text"]


def press(port, id_):
    req(f"http://127.0.0.1:{port}/event?" + urllib.parse.urlencode({"kind": "press", "id": id_}), {})


def script_state(port):
    return req(f"http://127.0.0.1:{port}/state")["behaviors"]["state"]


def page_state(port):
    v = json.loads(tool(port, "canvas_view", {"image": False}))
    return ((v.get("web") or {}).get("page") or {}).get("state") or {}


SCRIPT = r"""
var me = '%s';
sg.on('host', 'board', function (e) {
  var v = e.value || {};
  sg.set({ a: v.a || 0, b: v.b || 0, seq: e.seq, initial: !!e.initial, pushes: (sg.get('pushes') || 0) + 1 });
  sg.update('bar-a', { w: (8 + 4 * (v.a || 0)) + '%%' }, 200);
  sg.update('bar-b', { w: (8 + 4 * (v.b || 0)) + '%%' }, 200);
  if (!e.initial) sg.http('/kv/ack-' + me, { method: 'PUT', body: { value: { seq: e.seq } } });
});
sg.on('press', 'vote-a', function () { sg.http('/kv/board/add', { body: { a: 1 } }); });
sg.on('press', 'vote-b', function () { sg.http('/kv/board/add', { body: { b: 1 } }); });
"""

PAGE = """<!doctype html><html><head><meta charset="utf-8"></head>
<body style="margin:0;background:#16202c;color:#fff;font:20px system-ui;display:flex;align-items:center;justify-content:center;height:100vh">
<div>ページ: A <b id="a">-</b> ・ B <b id="b">-</b></div>
<script>
sg.onHost('board', function (e) {
  var v = e.value || {};
  document.getElementById('a').textContent = v.a || 0;
  document.getElementById('b').textContent = v.b || 0;
  sg.setState({ a: v.a || 0, b: v.b || 0, seq: e.seq });
});
</script></body></html>"""


def screen(device):
    return [
        {"id": "bg", "type": "shape", "x": 0, "y": 0, "w": "100%", "h": "100%", "fill": "#F3EEE4"},
        {"id": "t", "type": "text", "x": "4%", "y": "3%", "w": "92%", "h": "9%",
         "text": f"家族の投票（{device}）", "size": 26, "weight": "bold", "color": "#3A2A1A"},
        {"id": "la", "type": "text", "x": "4%", "y": "15%", "w": "30%", "h": "8%", "text": "A: {{a}}",
         "size": 24, "color": "#3A2A1A"},
        {"id": "bar-a", "type": "shape", "x": "4%", "y": "24%", "w": "8%", "h": "8%", "fill": "#E07A5F"},
        {"id": "lb", "type": "text", "x": "4%", "y": "35%", "w": "30%", "h": "8%", "text": "B: {{b}}",
         "size": 24, "color": "#3A2A1A"},
        {"id": "bar-b", "type": "shape", "x": "4%", "y": "44%", "w": "8%", "h": "8%", "fill": "#3D85C6"},
        {"id": "vote-a", "type": "button", "x": "4%", "y": "56%", "w": "44%", "h": "12%", "label": "A に入れる"},
        {"id": "vote-b", "type": "button", "x": "52%", "y": "56%", "w": "44%", "h": "12%", "label": "B に入れる"},
        {"id": "page", "type": "web", "x": "4%", "y": "72%", "w": "92%", "h": "24%", "html": PAGE},
    ]


def all_show(a, b, timeout=15):
    """Seconds until every device's script and page show a and b."""
    t0 = time.time()
    while time.time() - t0 < timeout:
        ok = True
        for _, port in DEVICES:
            s, p = script_state(port), page_state(port)
            if (s.get("a"), s.get("b"), p.get("a"), p.get("b")) != (a, b, a, b):
                ok = False
                break
        if ok:
            return round(time.time() - t0, 2)
        time.sleep(0.2)
    return None


def acks_since(n0):
    acks = req(H + "/acks")["acks"][n0:]
    out = {}
    for d, _ in DEVICES:
        ms = sorted(a["ms"] for a in acks if a["device"] == d)
        if ms:
            out[d] = {"n": len(ms), "median_ms": statistics.median(ms), "p90_ms": ms[max(0, int(len(ms) * 0.9) - 1)],
                      "max_ms": ms[-1]}
    return out


def main():
    os.makedirs(OUT, exist_ok=True)
    out = {"devices": [d for d, _ in DEVICES]}
    req(H + "/kv/board", {"value": {"a": 0, "b": 0}}, "PUT")
    for d, port in DEVICES:
        tool(port, "canvas_clear", {"background": "#F3EEE4"})
        tool(port, "canvas_put", {"elements": screen(d)})
        tool(port, "canvas_script", {"id": "vote", "code": SCRIPT % d})
    out["first_shown_s"] = all_show(0, 0, 30)
    out["links"] = {d: req(f"http://127.0.0.1:{p}/state").get("host") for d, p in DEVICES}
    # Presses on one device after another: every device follows.
    n0 = len(req(H + "/acks")["acks"])
    for i in range(10):
        press(DEVICES[i % len(DEVICES)][1], "vote-a" if i % 3 else "vote-b")
        time.sleep(0.4)
    a, b = 6, 4
    out["after_turns_all_same_s"] = all_show(a, b)
    out["push_to_ack"] = acks_since(n0)
    # Presses together: 10 on each device at the same moment.
    n0 = len(req(H + "/acks")["acks"])
    threads = [threading.Thread(target=lambda p=port: [press(p, "vote-a") for _ in range(10)]) for _, port in DEVICES]
    t0 = time.time()
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    a += 10 * len(DEVICES)
    out["together_presses_s"] = round(time.time() - t0, 2)
    out["after_together_all_same_s"] = all_show(a, b)
    out["host_board"] = req(H + "/kv/board")["value"]
    out["push_to_ack_together"] = acks_since(n0)
    # The spirit writes with its tool (on the first device).
    tool(DEVICES[0][1], "host_http", {"method": "POST", "path": "/kv/board/add", "body": {"b": 5}})
    b += 5
    out["after_spirit_all_same_s"] = all_show(a, b)
    for d, port in DEVICES:
        req(f"http://127.0.0.1:{port}/snapshot?name=" + urllib.parse.quote(f"{NAME}/{d}"), {})
    # The Host's peer restarts while the board changes: the devices come
    # back by themselves (no request of theirs) and catch up.
    if RESTART:
        subprocess.run(RESTART, shell=True)
        time.sleep(0.5)
        req(H + "/kv/board", {"value": {"a": 100, "b": 200}}, "PUT")
        out["after_restart_all_same_s"] = all_show(100, 200, 40)
        out["links_after_restart"] = {d: req(f"http://127.0.0.1:{p}/state").get("host") for d, p in DEVICES}
    out["pushes_seen"] = {d: script_state(p).get("pushes") for d, p in DEVICES}
    with open(os.path.join(OUT, "multi.json"), "w") as f:
        json.dump(out, f, indent=1, ensure_ascii=False)
    print(json.dumps(out, ensure_ascii=False, indent=1), flush=True)


if __name__ == "__main__":
    main()
