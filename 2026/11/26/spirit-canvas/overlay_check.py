"""Drive a fresh NO_SPIRIT lab app. Needs Pillow; never calls a model."""
import argparse
import base64
import io
import json
import subprocess
import time
from pathlib import Path
from urllib.request import Request, urlopen

from PIL import Image, ImageCms

INITIAL = ("#ed381c", "#214bde")
EDITED = ("#15b86e", "#f4be21")
CREATED = ("#bd42dc", "#18c6cb")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--out", type=Path, required=True)
    screen = parser.add_mutually_exclusive_group()
    screen.add_argument("--mac-window", help="CGWindowID of this lab instance")
    screen.add_argument("--android-serial", help="dedicated Android emulator with adb on PATH")
    screen.add_argument("--ios-udid", help="dedicated booted iOS simulator")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    observations = {}

    def call(path, data=None):
        body = data.encode() if isinstance(data, str) else (
            json.dumps(data).encode() if data is not None else None
        )
        with urlopen(Request(f"http://127.0.0.1:{args.port}{path}", data=body), timeout=20) as response:
            return json.load(response)

    def tool(name, **params):
        result = call("/tool?name=" + name, params)
        if not result["ok"]:
            raise RuntimeError(result["text"])
        return result

    def web(code, element="page"):
        return tool("canvas_web_eval", id=element, js=code)["text"]

    def element(name, kind, x, y, **more):
        return dict(id=name, type=kind, x=x, y=y, w="40%", h="38%", **more)

    def html(color):
        return (f'<div id="swatch" style="position:fixed;inset:0;background:{color}"></div>'
                '<script>window.ticks=0; setInterval(()=>++window.ticks,100);</script>'
                '</body></html>')

    def canvas_image(name):
        shot = call(f"/snapshot?inline=1&name=overlay-{name}")
        raw = base64.b64decode(shot["png"])
        (args.out / f"{name}-canvas.png").write_bytes(raw)
        with Image.open(io.BytesIO(raw)) as image:
            rgb = image.convert("RGB")
        return [rgb.getpixel((int(rgb.width*x), int(rgb.height*y)))
                for x, y in ((.24, .24), (.74, .24), (.24, .74), (.74, .74))]

    def window_image(name):
        path = args.out / f"{name}-window.png"
        if args.mac_window:
            subprocess.run(["screencapture", "-x", "-o", "-l", args.mac_window, str(path)], check=True)
        elif args.android_serial:
            path.write_bytes(subprocess.check_output(["adb", "-s", args.android_serial, "exec-out", "screencap", "-p"]))
        elif args.ios_udid:
            subprocess.run(["xcrun", "simctl", "io", args.ios_udid, "screenshot", str(path)], check=True)
        else:
            return None
        with Image.open(path) as image:
            rgb = image.convert("RGB")
            if profile := image.info.get("icc_profile"):
                src = ImageCms.ImageCmsProfile(io.BytesIO(profile))
                rgb = ImageCms.profileToProfile(rgb, src, ImageCms.createProfile("sRGB"))
            small = rgb.resize((200, 160), Image.Resampling.NEAREST)
        counts = {}
        for color in (*INITIAL, *EDITED, *CREATED):
            target = bytes.fromhex(color[1:])
            counts[color] = sum(max(abs(a-b) for a, b in zip(px, target)) <= 6
                                for px in small.get_flattened_data())
        return counts

    def stage(name, expected, mode):
        deadline = time.monotonic() + 12
        while True:
            pixels = canvas_image(name)
            view = tool("canvas_view", image=True)
            if all(max(abs(a-b) for a, b in zip(px, bytes.fromhex(color[1:]))) <= 6
                   for px, color in zip(pixels, expected)):
                break
            if time.monotonic() >= deadline:
                raise AssertionError((name, pixels, expected, view["text"][-200:]))
            time.sleep(.15)
        assert view["images"] == 1 and "picture is missing or old" not in view["text"], view
        assert call("/state")["mode"] == mode
        screen = window_image(name)
        observations[name] = {"mode": mode, "samples_rgb": pixels, "tool_images": view["images"],
                              "window_color_counts_of_32000": screen}
        if screen is not None:
            if mode == "chat":
                assert sum(screen.values()) < 20, screen
            else:
                assert all(screen[c] > 250 for c in expected), screen

    start = call("/state")
    if start["entries"] or start["canvas"] or start["model"] is not None:
        raise SystemExit("Use a fresh dedicated lab instance with NO_SPIRIT=1")
    tool("canvas_clear", background="#151523")
    tool("canvas_put", elements=[element("panel", "shape", "5%", "5%", fill=INITIAL[0]),
                                 element("page", "web", "55%", "5%", html=html(INITIAL[1]))])
    tool("canvas_state", set={"score": 37})
    stage("before", INITIAL, "canvas")
    web("window.gameScore=37")
    call("/mode?m=chat", "")
    call("/send?dry=1", "Please change the game while I read the chat.")
    ticks_before = int(web("window.ticks"))
    tool("canvas_update", id="panel", props={"fill": EDITED[0]})
    web(f"document.getElementById('swatch').style.background='{EDITED[1]}'")
    tool("canvas_put", elements=[element("new_panel", "shape", "5%", "55%", fill=CREATED[0]),
                                 element("new_page", "web", "55%", "55%", html=html(CREATED[1]))])
    time.sleep(1.2)
    stage("covered", (*EDITED, *CREATED), "chat")
    ticks_covered = int(web("window.ticks"))
    assert ticks_covered > ticks_before and int(web("window.gameScore")) == 37
    assert call("/state")["behaviors"]["state"]["score"] == 37
    call("/mode?m=canvas", "")
    stage("returned", (*EDITED, *CREATED), "canvas")
    ticks_returned = int(web("window.ticks"))
    assert ticks_returned >= ticks_covered and int(web("window.gameScore")) == 37
    assert call("/state")["behaviors"]["state"]["score"] == 37
    observations["runtime"] = {"page_score": 37, "canvas_score": 37,
                               "ticks_open_chat_covered_returned": [ticks_before, ticks_covered, ticks_returned]}
    print(json.dumps(observations, indent=2))


if __name__ == "__main__":
    main()
