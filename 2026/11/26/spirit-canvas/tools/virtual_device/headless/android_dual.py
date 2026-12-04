"""Two disposable Android guests with separate control ports and private app data."""

import argparse
import hashlib
import io
import json
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from android_canvas import Guest
from PIL import Image, ImageChops


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--adb", type=Path, required=True)
    for name in ("a", "b"):
        parser.add_argument(f"--{name}-serial", required=True)
        parser.add_argument(f"--{name}-port", type=int, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if args.a_serial == args.b_serial or args.a_port == args.b_port:
        parser.error("give each guest its own serial and forwarded port")
    args.out.mkdir(parents=True, exist_ok=False)
    a = Guest(args.adb, args.a_serial, args.a_port, args.out)
    b = Guest(args.adb, args.b_serial, args.b_port, args.out)
    a.ensure_ready()
    b.ensure_ready()

    def b_state():
        code = "JSON.stringify({token:window.token,edits:window.edits,color:getComputedStyle(document.body).backgroundColor})"
        return json.loads(b.tool("canvas_web_eval", {"id": "web", "js": code}))

    def pixels_hash(path):
        with Image.open(path) as image:
            return hashlib.sha256(image.convert("RGBA").tobytes()).hexdigest()

    # A's persisted 2D/Web/3D fixture is created by android_canvas.py.
    a.tool("canvas_load", {"name": "headless-check"})
    a.wait_for_page()
    b.tool("canvas_clear", {"background": "#111111"})
    b.tool(
        "canvas_put",
        {
            "elements": [
                {
                    "type": "web",
                    "id": "web",
                    "x": 60,
                    "y": 2,
                    "w": 110,
                    "h": 80,
                    "html": '<html><body data-ready="yes" style="margin:0;background:#0055e1">'
                    '<button aria-label="vote" style="position:fixed;inset:0;width:100%;height:100%;border:0;background:transparent" '
                    "onclick=\"document.body.style.backgroundColor='#eb05a0';window.edits++\"></button>"
                    "<script>window.token=crypto.randomUUID();window.edits=0;</script></body></html>",
                }
            ]
        },
    )
    b.wait_for_page()
    time.sleep(0.7)
    result = {
        "aBefore": a.capture("a-before"),
        "bBefore": b.capture("b-before"),
        "bInitialPage": b_state(),
        "bPid": b.adb("shell", "pidof", b.package),
    }
    # Locate the real native page on its own virtual display and send an
    # Android input event to its button. No input is delivered to the host.
    screenshot = subprocess.check_output(
        [str(args.adb), "-s", args.b_serial, "exec-out", "screencap", "-p"]
    )
    screen = Image.open(io.BytesIO(screenshot)).convert("RGB")
    target = Image.new("RGB", screen.size, (0, 85, 225))
    diff = ImageChops.difference(screen, target)
    mask = ImageChops.lighter(
        ImageChops.lighter(diff.getchannel("R"), diff.getchannel("G")),
        diff.getchannel("B"),
    )
    bounds = mask.point(lambda v: 255 if v <= 2 else 0).getbbox()
    if bounds is None:
        raise RuntimeError("guest screenshot has no blue button")
    x, y = (bounds[0] + bounds[2]) // 2, (bounds[1] + bounds[3]) // 2
    result["nativeTap"] = {"x": x, "y": y, "guestScreenshotSize": list(screen.size)}
    with ThreadPoolExecutor(max_workers=2) as pool:
        change_a = pool.submit(
            a.tool, "canvas_update", {"id": "box", "props": {"color": "#00ff22"}}
        )
        change_b = pool.submit(b.adb, "shell", "input", "tap", str(x), str(y))
        result["updates"] = [change_a.result(), change_b.result()]
    time.sleep(0.7)
    result["aAfterEdit"] = a.capture("a-edited")
    result["bAfterEdit"] = b.capture("b-edited")
    result["bEditedPage"] = b_state()

    # In this lab /mode is a view switch. Use a separate stored scene and a
    # cold process for an independent restoration check, without a model.
    a.request("/mode?m=chat", {})
    a.request("/mode?m=canvas", {})
    a.tool("canvas_clear", {"background": "#111111"})
    a.tool(
        "canvas_put",
        {
            "elements": [
                {
                    "id": "other",
                    "type": "shape",
                    "x": 10,
                    "y": 5,
                    "w": 20,
                    "h": 20,
                    "fill": "#00dc37",
                }
            ]
        },
    )
    a.tool("canvas_save", {"name": "dual-other"})
    result["aOtherScene"] = a.capture("a-other")
    a.restart()
    result["aRestoredScene"] = a.tool("canvas_load", {"name": "headless-check"})
    a.wait_for_page()
    time.sleep(0.7)
    result["aRestored"] = a.capture("a-restored")
    result["bRetained"] = b.capture("b-retained")
    result["bRetainedPage"] = b_state()
    result["bRetainedPid"] = b.adb("shell", "pidof", b.package)
    result["bPixelHashes"] = [
        pixels_hash(args.out / f"{name}.png") for name in ("b-edited", "b-retained")
    ]
    result["bOwnScenes"] = b.tool("canvas_scenes", {})
    checks = {
        "aUpdated": result["aBefore"]["red3d"] > 100
        and result["aAfterEdit"]["red3d"] == 0,
        "aOtherSeparate": result["aOtherScene"]["green2d"] == 400,
        "aRestored": result["aRestored"]["red3d"] == result["aBefore"]["red3d"],
        "bUpdated": result["bBefore"]["bluePage"] > 1000
        and result["bAfterEdit"]["pinkPage"] > 1000
        and result["bEditedPage"]["edits"] == 1,
        "bSurvived": result["bPid"] == result["bRetainedPid"]
        and result["bEditedPage"] == result["bRetainedPage"]
        and result["bInitialPage"]["token"] == result["bEditedPage"]["token"],
        "bPixelsIdentical": len(set(result["bPixelHashes"])) == 1,
        "separatePrivateFiles": "headless-check" not in result["bOwnScenes"]
        and "dual-other" not in result["bOwnScenes"],
    }
    result["checks"] = checks
    (args.out / "measure.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result), flush=True)
    if not all(checks.values()):
        raise RuntimeError(checks)


if __name__ == "__main__":
    main()
