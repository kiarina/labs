"""Tap a real Flutter button in the never-ordered macOS renderer."""
import argparse
import json
from pathlib import Path
import time

from mac_render import api, capture, renderer
from PIL import Image, ImageChops


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    out = args.out.resolve()
    exe = args.app.resolve() / "Contents/MacOS/spirit_canvas"
    scene = {
        "name": "interaction", "design": None, "background": "#142235",
        "state": {"count": 0},
        "elements": [
            {"id": "marker", "type": "shape", "x": 30, "y": 30, "w": 290, "h": 100, "fill": "#E83232"},
            {"id": "number", "type": "text", "x": 52, "y": 50, "w": 240, "h": 64,
             "text": "Count: {{count}}", "size": 32},
            {"id": "increment", "type": "button", "x": 40, "y": 160, "w": 230, "h": 66,
             "label": "Count +1", "on": {"press": [
                 {"do": "add", "key": "count", "by": 1},
                 {"do": "update", "id": "marker", "props": {"fill": "#22D798"}},
             ]}},
        ],
    }
    rows = {}
    with renderer(exe, out, "ordered-out") as port:
        api(port, "/scene", scene)
        rows["before"] = capture(port, out, 1, "01-before")
        assert rows["before"]["match"]
        rows["miss"] = api(port, "/tap", {"x": 352, "y": 190})
        assert rows["miss"]["values"]["count"] == 0 and rows["miss"]["lastEvent"] is None
        rows["afterMiss"] = capture(port, out, 1, "02-miss")
        assert rows["afterMiss"]["match"]
        clock = time.monotonic()
        rows["hit"] = api(port, "/tap", {"x": 150, "y": 191})
        assert rows["hit"]["lastEvent"]["event"] == "press"
        assert rows["hit"]["lastEvent"]["id"] == "increment"
        assert rows["hit"]["values"]["count"] == 1
        rows["afterHit"] = capture(port, out, 2, "03-hit")
        rows["msFromRequestToMatchingPng"] = round((time.monotonic() - clock) * 1000)
        assert rows["afterHit"]["match"]
        rows["secondHit"] = api(port, "/tap", {"x": 150, "y": 191})
        assert rows["secondHit"]["values"]["count"] == 2
        rows["afterSecondHit"] = capture(port, out, 2, "04-hit-again")
        # The second press keeps the same green background. Compare the
        # number glyph region, excluding the button's transient ripple.
        region = (52, 50, 292, 114)
        with Image.open(out / "03-hit.png") as first, Image.open(out / "04-hit-again.png") as second:
            delta = ImageChops.difference(first.convert("RGB").crop(region), second.convert("RGB").crop(region))
            rows["changedNumberPixels"] = sum(n for n, color in delta.getcolors(240 * 64) if max(color) > 16)
        assert rows["changedNumberPixels"] > 30, "second capture still displays the first count"
        for tag in ("miss", "hit", "secondHit"):
            w = rows[tag]["window"]
            assert not w["ordered"] and not w["active"] and w["onScreenLayer0Count"] == w["orderRequests"] == 0
    (out / "result.json").write_text(json.dumps(rows, indent=2) + "\n")
    print("Passed", rows["afterHit"], rows["msFromRequestToMatchingPng"], "ms")


if __name__ == "__main__":
    main()
