"""Model-free check of canvases in the chat (Part 17): the spirit puts a
canvas at the bottom of the chat (choices and its body), the user picks one,
the history scrolls away and back (the canvas keeps its state), the user
writes and the canvas ends as a card; a second one ends by the spirit with
its own result line, a third is replaced by a fourth. Window pictures go
under work/logs/<name>/.

NO_SPIRIT=1 CONTROL_PORT=8813 START_MODE=chat mise run run > work/logs/chat-run.log
python3 chat_check.py [name] [port]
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
B = f"http://127.0.0.1:{PORT}"
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "work", "logs", NAME)
LOG = os.path.join(HERE, "work", "logs", "chat-run.log")
PROC = '(first process whose bundle identifier is "dev.kiarina.labs.spiritCanvas")'
X, Y, W, H = 120, 60, 880, 980


def call(path, body=None, raw=False):
    data = None if body is None else (body.encode() if raw else json.dumps(body, ensure_ascii=False).encode())
    req = urllib.request.Request(B + path, data=data, method="POST" if data is not None else "GET")
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())


def tool(name, args):
    r = call("/tool?" + urllib.parse.urlencode({"name": name}), args)
    print(name, args.get("action", ""), "→", r["text"][:120], flush=True)
    return r


def say(role, text):
    if role == "user":
        call("/send?dry=1", text, raw=True)
    else:
        call("/entry?role=" + role, text, raw=True)
    time.sleep(0.5)


def shot(label):
    path = os.path.join(OUT, f"{label}.png")
    # The app's own window, even under others.
    wid = subprocess.run(["swift", os.path.join(HERE, "tools", "window_id.swift")],
                         capture_output=True, text=True).stdout.strip()
    subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", path])
    print("picture", path, flush=True)


def loaded():
    with open(LOG, errors="ignore") as f:
        return f.read().count("Unpacking glTF")


def choices_canvas():
    return [
        {"id": "bg", "type": "shape", "x": 0, "y": 0, "w": "100%", "h": "100%", "fill": "#FFF4E6"},
        {"id": "q", "type": "text", "x": "4%", "y": "6%", "w": "60%", "h": "16%",
         "text": "きょうのおやつ、どれにする？", "size": 24, "color": "#5A3A22", "weight": "bold"},
        {"id": "pick", "type": "choices", "x": "4%", "y": "26%", "w": "56%", "h": "66%",
         "options": ["プリン", "どら焼き", "フルーツタルト"], "submit_label": "これにする"},
        {"id": "me", "type": "vrm", "x": "62%", "y": 0, "w": "38%", "h": "100%", "framing": "bust",
         "pose": "wave", "expression": "happy"},
    ]


def main():
    os.makedirs(OUT, exist_ok=True)
    for prop, v in (("position", f"{{{X}, {Y}}}"), ("size", f"{{{W}, {H}}}")):
        subprocess.run(["osascript", "-e", f"tell application \"System Events\" to tell {PROC} to "
                        f"set {prop} of window 1 to {v}"])
    call("/mode?m=chat", {})
    out = {}
    # Some talk first, so there is history to scroll.
    for i in range(6):
        say("user", f"（前の話 {i + 1}）きのうは何してた？")
        say("spirit", f"（前の話 {i + 1}）お散歩して、本を少し読んだよ。")
    say("user", "おやつ、何がいいかな")
    say("spirit", "いくつか出してみるね。")
    before = loaded()
    r = tool("chat_canvas", {"action": "post", "title": "おやつを選ぶ", "aspect": 1.7})
    out["size"] = r["text"]
    tool("canvas_put", {"elements": choices_canvas()})
    t0 = time.time()
    while loaded() < before + 1 and time.time() - t0 < 30:
        time.sleep(0.2)
    time.sleep(1.5)
    shot("chat-1-live")
    # The user picks; the canvas answers by itself.
    call("/event?" + urllib.parse.urlencode({"kind": "choose", "id": "pick", "value": "プリン"}), {})
    call("/event?" + urllib.parse.urlencode({"kind": "submit", "id": "pick", "value": "プリン"}), {})
    tool("canvas_update", {"id": "me", "props": {"pose": "cheer"}})
    tool("canvas_update", {"id": "q", "props": {"text": "プリン、いいね！"}})
    time.sleep(1)
    shot("chat-2-picked")
    # Scrolled away and back: the same canvas, nothing loaded again.
    loads = loaded()
    call("/scroll?to=top", {})
    time.sleep(1)
    shot("chat-3-scrolled-up")
    call("/scroll?to=bottom", {})
    time.sleep(1)
    out["reloaded_after_scroll"] = loaded() - loads
    st = call("/state")
    out["live_after_scroll"] = st.get("chat_canvas")
    out["elements_after_scroll"] = len(st["canvas"])
    # The user writes: it ends.
    say("user", "じゃあプリンにする！")
    st = call("/state")
    out["live_after_write"] = st.get("chat_canvas")
    out["card_1"] = [e.get("card") for e in st["entries"] if e["role"] == "canvas"][-1]
    out["notice"] = st["notices"][-1:] if st["notices"] else []
    say("spirit", "了解、冷蔵庫に冷やしておくね。ほかに何か要る？")
    # A second one, ended by the spirit with its own line.
    tool("chat_canvas", {"action": "post", "title": "買い物リスト", "aspect": 2.2})
    tool("canvas_put", {"elements": [
        {"id": "bg", "type": "shape", "x": 0, "y": 0, "w": "100%", "h": "100%", "fill": "#EAF4EC"},
        {"id": "list", "type": "choices", "x": "5%", "y": "8%", "w": "90%", "h": "84%",
         "label": "足りないもの", "options": ["牛乳", "卵", "砂糖", "バナナ"], "multiple": True,
         "submit_label": "決定"}]})
    time.sleep(1)
    call("/event?" + urllib.parse.urlencode({"kind": "submit", "id": "list", "value": '["牛乳","卵"]'}), {})
    tool("chat_canvas", {"action": "result", "result": "牛乳と卵を買う"})
    shot("chat-4-second")
    tool("chat_canvas", {"action": "end"})
    say("spirit", "牛乳と卵をリストに入れたよ。")
    # A third, replaced by a fourth.
    tool("chat_canvas", {"action": "post", "title": "天気"})
    tool("canvas_put", {"elements": [
        {"id": "t", "type": "text", "x": "5%", "y": "30%", "w": "90%", "h": "40%", "text": "☀ 晴れ 18℃",
         "size": 40, "align": "center"}]})
    time.sleep(0.5)
    tool("chat_canvas", {"action": "post", "title": "あしたの予定", "aspect": 2.4})
    tool("canvas_put", {"elements": [
        {"id": "bg", "type": "shape", "x": 0, "y": 0, "w": "100%", "h": "100%", "fill": "#1F2A44"},
        {"id": "t", "type": "text", "x": "5%", "y": "20%", "w": "90%", "h": "60%",
         "text": "10:00 散歩\n14:00 本を読む", "size": 28, "color": "#FFFFFF"}]})
    time.sleep(1)
    shot("chat-5-history")
    st = call("/state")
    out["cards"] = [e.get("card") for e in st["entries"] if e["role"] == "canvas"]
    out["live_at_end"] = st.get("chat_canvas")
    with open(os.path.join(OUT, "chat.json"), "w") as f:
        json.dump(out, f, indent=1, ensure_ascii=False)
    print(json.dumps(out, ensure_ascii=False, indent=1), flush=True)


if __name__ == "__main__":
    main()
