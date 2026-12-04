"""Exercise both live canvases in a disposable macOS lab window. Requires Pillow."""
import argparse
import io
import json
import subprocess
import time
from pathlib import Path
from urllib.request import Request, urlopen

from PIL import Image


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", required=True, type=int)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    helper = args.out / "window_event"
    source = Path(__file__).resolve().parents[1] / "input" / "window_event.swift"
    subprocess.run(["swiftc", source, "-o", helper], check=True)
    pid = subprocess.check_output(["lsof", f"-tiTCP:{args.port}", "-sTCP:LISTEN"], text=True).strip()
    host = f"http://127.0.0.1:{args.port}"
    records = {}

    def request(path, data=None):
        body = json.dumps(data).encode() if data is not None else None
        req = Request(host + path, data=body, headers={"Content-Type": "application/json"})
        with urlopen(req, timeout=12) as response:
            return response.read()

    def state():
        return json.loads(request("/state"))

    def action(name, **kw):
        result = json.loads(request("/action", {"action": name, **kw}))
        if "error" in result:
            raise ValueError(result)
        time.sleep(.12)

    def wait_for(label, predicate, timeout=5):
        end = time.monotonic() + timeout
        while True:
            s = state()
            if predicate(s):
                return s
            if time.monotonic() > end:
                raise AssertionError(f"{label}: {s}")
            time.sleep(.08)

    def record(label):
        s = state()
        records[label] = {k: s.get(k) for k in (
            "mode", "baseKind", "tick", "score", "count", "chatInput", "draft", "scroll",
            "maxScroll", "live", "result", "baseColor", "chatLabel", "baseState", "chatState",
            "visibleMessageCount", "latestSpiritMessage", "endedBy")}
        (args.out / "observations.json").write_text(json.dumps(records, ensure_ascii=False, indent=2) + "\n")
        return s

    def click(name):
        # After a mode change, scrolling and a canvas resize are scheduled on
        # subsequent frames. Resolve the hit point once its layout settles.
        time.sleep(.35)
        s = state()
        point = s["points"][name]
        time.sleep(.15)
        s = state()
        if s["points"][name] != point:
            time.sleep(.35)
            s = state()
        point = s["points"][name]
        w, h = map(float, subprocess.check_output([helper, pid, "size"], text=True).split())
        content = s["size"]
        x = point["x"] / content["width"]
        y = (h - content["height"] + point["y"]) / h
        subprocess.run([helper, pid, "click", str(x), str(y)], check=True)
        time.sleep(.18)

    def key(code):
        subprocess.run([helper, pid, "key", str(code)], check=True)

    def shot(target, name):
        data = request("/shot?target=" + target)
        image = Image.open(io.BytesIO(data)).convert("RGB")
        (args.out / (name + ".png")).write_bytes(data)
        return image

    def pixels(image, rgb):
        return sum(n for n, color in image.getcolors(image.width * image.height) if color == rgb)

    action("reset")
    action("baseKind", value="game")
    action("mode", value="base")
    click("baseButton")
    wait_for("game received click", lambda s: s["score"] == 1)
    click("messages")
    wait_for("message box", lambda s: s["mode"] == "messages")
    click("chatButton")
    click("chatInput")
    for k in (83, 84, 85):  # keypad 123
        key(k)
    wait_for("text reached live card", lambda s: s["chatInput"] == "123" and s["count"] == 1)
    click("composer")
    for k in (86, 87):  # keypad 45
        key(k)
    a = record("message-box")
    assert a["draft"] == "45" and a["score"] == 1 and a["visibleMessageCount"] == 1
    shot("ui", "01-messages")
    game_before = shot("base", "game-before")

    click("overlay")
    wait_for("history", lambda s: s["mode"] == "overlay")
    action("scroll", value="bottom")
    click("chatButton")
    b = record("history-live-card")
    assert b["chatState"] == a["chatState"] and b["chatInput"] == "123" and b["count"] == 2
    assert b["baseState"] == a["baseState"] and b["score"] == 1 and b["draft"] == "45"

    click("baseButton")
    assert state()["score"] == 1, "tap reached the covered game"
    action("editBase", color="#26BD70")
    action("editChat", label="Confirmed")
    game_after = shot("base", "game-edited-under-history")
    red = (230, 71, 50)
    green = (38, 189, 112)
    colors = {"before_red": pixels(game_before, red), "before_green": pixels(game_before, green),
              "edited_red": pixels(game_after, red), "edited_green": pixels(game_after, green)}
    assert colors["before_red"] > 500 and colors["before_green"] == 0, colors
    assert colors["edited_green"] > 500 and colors["edited_red"] == 0, colors
    shot("chat", "chat-edited-under-history")
    shot("ui", "02-history")
    record("edited")
    action("scroll", value="top")
    s = state()
    assert s["maxScroll"] > 150, s
    action("scroll", value=round(s["maxScroll"] / 3))
    older = record("older-history")
    assert 0 < older["scroll"] < older["maxScroll"] - 50
    click("messages")
    compact = record("compact-while-reading-older-history")
    assert compact["chatState"] == a["chatState"] and compact["chatLabel"] == "Confirmed"
    assert compact["draft"] == "45" and compact["chatInput"] == "123"
    action("post", role="author", text="押しやすくしたよ。")
    continued = state()
    assert continued["visibleMessageCount"] == 1 and continued["latestSpiritMessage"] == "押しやすくしたよ。"
    assert continued["live"] and continued["chatState"] == a["chatState"]
    click("chatButton")
    click("chatInput")
    key(124)  # end of the existing draft (may have been selected on focus)
    key(88)  # keypad 6
    wait_for("same chat input remains usable", lambda s: s["chatInput"] == "1236")
    click("overlay")
    back = record("history-restored")
    assert abs(back["scroll"] - older["scroll"]) <= 1, (older["scroll"], back["scroll"])
    assert back["count"] == 3 and back["baseState"] == a["baseState"] and back["tick"] > a["tick"]
    assert state()["live"]
    click("messages")
    shot("ui", "03-returned")
    click("send")
    ended = record("ended-on-user-message")
    assert not ended["live"] and ended["score"] == 1 and ended["baseState"] == a["baseState"]
    assert "1236" in ended["result"] and not ended["draft"], ended
    click("overlay")
    action("scroll", value="bottom")
    shot("ui", "04-result")
    action("newChat")
    action("baseKind", value="room")
    click("messages")
    click("chatButton")
    room = record("room-with-new-card")
    assert room["live"] and room["count"] == 1
    click("overlay")
    assert state()["chatState"] == room["chatState"]
    action("end")
    assert not state()["live"]
    record("room-explicit-end")
    action("newChat")
    action("post", role="otherSpirit", text="私も試したよ。")
    click("messages")
    other = record("next-spirit-message")
    assert not other["live"] and other["latestSpiritMessage"] == "私も試したよ。"
    (args.out / "pixels.json").write_text(json.dumps(colors, indent=2) + "\n")
    print("Passed", colors)


if __name__ == "__main__":
    main()
