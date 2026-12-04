"""Exercise a card that is visible only in expanded history. Requires Pillow."""
import argparse
import json
from pathlib import Path
import subprocess
import time
from urllib.request import Request, urlopen

from PIL import Image


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    helper = args.out / "window_event"
    source = Path(__file__).resolve().parents[1] / "input" / "window_event.swift"
    subprocess.run(["swiftc", source, "-o", str(helper)], check=True)
    pid = subprocess.check_output(
        ["lsof", f"-tiTCP:{args.port}", "-sTCP:LISTEN"], text=True
    ).strip()
    if not pid.isdigit():
        raise RuntimeError("expected one lab process")
    root = f"http://127.0.0.1:{args.port}"
    results = {"observations": {}, "pixels": {}}

    def get(path, args=None):
        body = json.dumps(args).encode() if args is not None else None
        req = Request(root + path, data=body, headers={"Content-Type": "application/json"})
        with urlopen(req, timeout=12) as response:
            return response.read()

    def state():
        return json.loads(get("/state"))

    def save():
        (args.out / "results.json").write_text(json.dumps(results, indent=2, ensure_ascii=False) + "\n")

    def record(name):
        value = state()
        results["observations"][name] = {k: v for k, v in value.items() if k != "points"}
        save()
        return value

    def until(check):
        for _ in range(50):
            s = state()
            if check(s):
                return s
            time.sleep(.1)
        raise RuntimeError(f"unexpected state: {s}")

    def action(name, **kwargs):
        get("/action", {"action": name, **kwargs})
        time.sleep(.2)

    def event(*command):
        return subprocess.check_output([str(helper), pid, *command], text=True).strip()

    def click(target):
        time.sleep(.3)
        s = state()
        point = s["points"][target]
        if point is None:
            raise AssertionError(f"no visible {target}")
        _, height = map(float, event("size").split())
        x = point["x"] / s["size"]["width"]
        y = (height - s["size"]["height"] + point["y"]) / height
        event("click", str(x), str(y))
        time.sleep(.15)

    def type_keys(*keycodes):
        for k in keycodes:
            event("key", str(k))

    def shot(target, label):
        out = args.out / f"{label}.png"
        if target == "window":
            wid = event("window")
            subprocess.run(["screencapture", "-x", "-o", "-l", wid, str(out)], check=True)
        else:
            out.write_bytes(get(f"/shot?target={target}"))
        with Image.open(out) as im:
            colors = im.convert("RGB").getcolors(im.width * im.height)
        # Chroma ranges include the window capture's color-space conversion.
        magenta = sum(n for n, (r, g, b) in colors if r > 150 and b > 120 and r > g + 65 and b > g + 70)
        mint = sum(n for n, (r, g, b) in colors if g > 145 and b > 85 and g > r + 62 and b > r + 45 and g > b + 14)
        value = {"magenta": magenta, "mint": mint}
        results["pixels"][label] = value
        save()
        return value

    try:
        assert state()["historyOnlyCard"] is True, "build with HISTORY_ONLY_CARD=true"
        action("reset")
        action("mode", value="base")
        click("baseButton")
        until(lambda s: s["score"] == 1)
        click("overlay")
        action("scroll", value="bottom")
        click("chatButton")
        click("chatInput")
        type_keys(83, 84, 85)  # keypad 1, 2, 3
        until(lambda s: s["chatInput"] == "123" and s["count"] == 1)
        current = record("opened-with-input")
        assert shot("chat", "01-initial-card")["magenta"] == 0
        assert shot("window", "02-initial-history-window")["magenta"] == 0
        action("scroll", value=round(current["maxScroll"] / 3))
        reading = record("reading-earlier")
        assert 0 < reading["scroll"] < reading["maxScroll"] - 50
        click("messages")
        until(lambda s: s["mode"] == "messages")
        click("composer")
        type_keys(86, 87)  # keypad 4, 5
        until(lambda s: s["draft"] == "45")
        action("editChat", color="#EB22CC", label="Edited in background")
        # The author's follow-up becomes the sole message in the compact UI.
        action("post", role="author", text="Edited while history was closed")
        hidden = record("edited-while-closed")
        assert hidden["live"] and hidden["visibleMessageCount"] == 1
        assert hidden["latestSpiritMessage"] == "Edited while history was closed"
        assert shot("chat", "03-hidden-spirit-card")["magenta"] > 500
        assert shot("window", "04-hidden-owner-window")["magenta"] == 0
        assert shot("ui", "05-hidden-owner-flutter")["magenta"] == 0
        click("chatButton")  # click where the covered card button is laid out
        blocked = record("concealed-button-received-no-click")
        assert blocked["count"] == 1 and blocked["score"] == 1
        click("overlay")
        until(lambda s: s["mode"] == "overlay")
        restored = record("restored-reading-position")
        assert abs(restored["scroll"] - reading["scroll"]) <= 1
        assert restored["chatInput"] == "123" and restored["draft"] == "45"
        assert restored["count"] == restored["score"] == 1
        assert restored["baseState"] == current["baseState"]
        assert restored["chatState"] == current["chatState"]
        assert restored["chatController"] == current["chatController"]
        assert restored["tick"] > current["tick"]
        action("scroll", value="bottom")
        assert shot("window", "06-reopened-owner-window")["magenta"] > 500
        assert shot("chat", "07-reopened-spirit-card")["magenta"] > 500
        click("chatButton")
        click("chatInput")
        type_keys(124, 88)  # right arrow, keypad 6
        until(lambda s: s["count"] == 2 and s["chatInput"] == "1236")
        click("messages")
        action("end")
        until(lambda s: not s["live"])
        action("newChat")
        action("editChat", color="#26D598", label="Created in background")
        fresh = record("created-while-closed")
        assert fresh["mode"] == "messages" and fresh["count"] == 0 and fresh["chatInput"] == ""
        assert fresh["chatController"] != current["chatController"] and fresh["score"] == 1
        assert shot("chat", "08-new-hidden-spirit-card")["mint"] > 500
        assert shot("window", "09-new-hidden-owner-window")["mint"] == 0
        click("overlay")
        action("scroll", value="bottom")
        assert shot("window", "10-new-reopened-owner-window")["mint"] > 500
        click("chatButton")
        until(lambda s: s["count"] == 1)
        last = record("new-card-after-first-interaction")
        assert last["chatState"] == fresh["chatState"] and last["draft"] == "45"
        results["pass"] = True
        save()
        print("Passed", results["pixels"])
    finally:
        helper.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
