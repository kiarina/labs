"""Exercise the canvas in a dedicated, foreground Android guest started with -no-window."""

import argparse
import base64
import json
import subprocess
import time
from pathlib import Path
from urllib.error import URLError
from urllib.request import Request, urlopen

from PIL import Image


class Guest:
    package = "dev.kiarina.labs.spirit_canvas"

    def __init__(self, adb, serial, port, out):
        if not serial.startswith("emulator-"):
            raise ValueError("use a disposable emulator")
        self.executable, self.serial, self.out = adb, serial, out
        self.base = f"http://127.0.0.1:{port}"

    def adb(self, *command):
        return subprocess.check_output(
            [str(self.executable), "-s", self.serial, *command], text=True
        ).strip()

    def request(self, path, data=None, timeout=20):
        body = None if data is None else json.dumps(data).encode()
        with urlopen(Request(self.base + path, data=body), timeout=timeout) as r:
            return json.load(r)

    def tool(self, name, values, timeout=20):
        response = self.request("/tool?name=" + name, values, timeout)
        if not response["ok"]:
            raise RuntimeError(response["text"])
        return response["text"]

    def wait_for_page(self):
        for _ in range(40):
            try:
                value = self.tool(
                    "canvas_web_eval",
                    {"id": "web", "js": "document.body.dataset.ready"},
                )
                if value == "yes":
                    return
            except (OSError, ValueError, RuntimeError):
                pass
            time.sleep(0.25)
        raise RuntimeError("web view did not become ready")

    def capture(self, label, timeout=20):
        snap = self.request(f"/snapshot?name={label}&inline=1", {}, timeout)
        path = self.out / f"{label}.png"
        path.write_bytes(base64.b64decode(snap["png"]))
        with Image.open(path) as image:
            rgb = image.convert("RGB")
            counts = rgb.getcolors(rgb.width * rgb.height)
            world = rgb.crop((0, 102, 180, 252))
            reds = sum(
                n
                for n, (r, g, b) in world.getcolors(world.width * world.height)
                if r > 90 and r > g * 1.8 and r > b * 1.8
            )
            return {
                "size": list(rgb.size),
                "green2d": sum(n for n, col in counts if col == (0, 220, 55)),
                "bluePage": sum(n for n, col in counts if col == (0, 85, 225)),
                "pinkPage": sum(n for n, col in counts if col == (235, 5, 160)),
                "red3d": reds,
            }

    def ensure_ready(self):
        for _ in range(60):
            try:
                if self.request("/state")["running"] is False:
                    return
            except (URLError, OSError, ValueError):
                pass
            time.sleep(0.25)
        raise RuntimeError("lab control port unavailable")

    def restart(self):
        self.adb("shell", "am", "force-stop", self.package)
        self.adb("shell", "am", "start", "-W", "-n", f"{self.package}/.MainActivity")
        self.ensure_ready()
        self.request("/mode?m=canvas", {})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--adb", type=Path, required=True)
    parser.add_argument("--serial", required=True, help="dedicated Android Emulator")
    parser.add_argument(
        "--port", type=int, required=True, help="loopback ADB forward to the lab"
    )
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if not args.serial.startswith("emulator-"):
        parser.error("use a disposable emulator")
    args.out.mkdir(parents=True, exist_ok=False)
    device = Guest(args.adb, args.serial, args.port, args.out)
    device.ensure_ready()
    page = (
        '<html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>'
        '<body data-ready="yes" style="margin:0;background:#0055e1"></body></html>'
    )
    device.request("/mode?m=canvas", {})
    device.tool("canvas_clear", {"background": "#111111"})
    put = device.tool(
        "canvas_put",
        {
            "elements": [
                {
                    "id": "card",
                    "type": "shape",
                    "x": 0,
                    "y": 0,
                    "w": 50,
                    "h": 50,
                    "fill": "#00dc37",
                },
                {
                    "id": "web",
                    "type": "web",
                    "x": 60,
                    "y": 2,
                    "w": 110,
                    "h": 80,
                    "html": page,
                },
                {
                    "id": "world",
                    "type": "world",
                    "x": 0,
                    "y": 102,
                    "w": 180,
                    "h": 150,
                    "sky": "#263a52",
                    "cam_x": 0,
                    "cam_y": 1,
                    "cam_z": -3,
                    "look_x": 0,
                    "look_y": 1,
                    "look_z": 0,
                    "fov": 40,
                },
                {
                    "id": "box",
                    "type": "box",
                    "in": "world",
                    "w": 1,
                    "h": 1,
                    "d": 1,
                    "x": 0,
                    "y": 0.5,
                    "z": 0,
                    "color": "#ff1515",
                    "glow": True,
                },
            ]
        },
    )
    device.wait_for_page()
    time.sleep(2)
    before = device.capture("created")
    change = device.tool(
        "canvas_web_eval",
        {
            "id": "web",
            "js": "document.body.style.backgroundColor='#eb05a0';getComputedStyle(document.body).backgroundColor",
        },
    )
    time.sleep(0.5)
    changed = device.capture("dom-edited")
    # Persist the same edit to the source; the live page's DOM is transient.
    device.tool(
        "canvas_update",
        {"id": "web", "props": {"html": page.replace("#0055e1", "#eb05a0")}},
    )
    device.wait_for_page()
    saved = device.tool("canvas_save", {"name": "headless-check"})
    pid_before = device.adb("shell", "pidof", device.package)
    device.restart()
    restored = device.tool("canvas_load", {"name": "headless-check"})
    device.wait_for_page()
    time.sleep(1)
    after = device.capture("restored")
    pid_after = device.adb("shell", "pidof", device.package)
    report = {
        "put": put,
        "domChange": change,
        "saved": saved,
        "loaded": restored,
        "pids": [pid_before, pid_after],
        "created": before,
        "domEdited": changed,
        "restored": after,
    }
    (args.out / "measure.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report), flush=True)
    if not (
        pid_before != pid_after
        and before["bluePage"] > 1000
        and before["pinkPage"] == 0
        and min(changed["pinkPage"], after["pinkPage"]) > 1000
        and all(
            s["green2d"] > 1000 and s["red3d"] > 100 for s in (before, changed, after)
        )
    ):
        raise RuntimeError("one or more pixel checks failed")


if __name__ == "__main__":
    main()
