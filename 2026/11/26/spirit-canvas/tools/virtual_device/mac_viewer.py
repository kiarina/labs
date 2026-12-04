"""Open an already-saved revision in the regular lab's visible macOS app, on another Mac."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import time

from PIL import Image, ImageCms
from io import BytesIO
from mac_render import api, pixels


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--scenes", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    # Resolve every saved revision before there is a user window.
    saved = {kind: (args.scenes / (kind + ".json")).read_bytes() for kind in ["widget", "web", "world"]}
    assert all(json.loads(blob)["state"]["revision"] == 2 for blob in saved.values())
    helper = args.out / "window_event"
    source = Path(__file__).resolve().parents[1] / "input" / "window_event.swift"
    subprocess.run(["swiftc", source, "-o", helper], check=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    env = dict(os.environ, CONTROL_PORT=str(port), NO_SPIRIT="1", START_MODE="canvas",
               SCENE_FILES="1", SAVED_SCENES_DIR=str(args.scenes.resolve()), LOG_DIR=str(args.out.resolve()))
    with (args.out / "app.log").open("wb") as log:
        child = subprocess.Popen([str(args.app / "Contents/MacOS/spirit_canvas"), "-NSAppSleepDisabled", "YES"],
                                 env=env, stdout=log, stderr=subprocess.STDOUT)
    report = {}
    try:
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            if child.poll() is not None:
                raise RuntimeError("viewer exited")
            try:
                initial = api(port, "/state")
                break
            except OSError:
                time.sleep(.15)
        else:
            raise RuntimeError("viewer did not start")
        assert not initial["canvas"] and not initial["entries"] and initial["model"] is None
        wid = subprocess.check_output([str(helper), str(child.pid), "window"], text=True).strip()
        for kind, blob in saved.items():
            loaded = api(port, "/tool?name=canvas_load", {"name": kind})
            assert loaded["ok"], loaded
            deadline = time.monotonic() + 18
            while time.monotonic() < deadline:
                file = api(port, f"/snapshot?name={kind}-canvas")["path"]
                if not file:
                    time.sleep(.25)
                    continue
                image = pixels(Path(file).read_bytes())
                path = args.out / f"{kind}-window.png"
                subprocess.run(["screencapture", "-x", "-o", "-l", wid, str(path)], check=True)
                with Image.open(path) as frame:
                    rgb = frame.convert("RGB")
                    if icc := frame.info.get("icc_profile"):
                        rgb = ImageCms.profileToProfile(rgb, ImageCms.ImageCmsProfile(BytesIO(icc)),
                                                        ImageCms.createProfile("sRGB"))
                    # The window chrome is outside the canvas. The three
                    # fixture scenes all contain a large green region.
                    small = rgb.resize((400, 300), Image.Resampling.NEAREST)
                    green = sum(n for n, (r, g, b) in small.getcolors(120000)
                                if g > 65 and g > r * 1.3 and g > b * 1.12)
                if green > 1000 and image["green"] > 500 and image["red"] < 100:
                    break
                time.sleep(.25)
            else:
                raise AssertionError((kind, image, green))
            state = api(port, "/state")
            assert state["behaviors"]["state"]["revision"] == 2
            assert {e["id"] for e in state["canvas"]} == {e["id"] for e in json.loads(blob)["elements"]}
            report[kind] = {"sha256": hashlib.sha256(blob).hexdigest(), "revision": 2,
                            "canvas": image, "window_green_of_120000": green}
            print(kind, report[kind], flush=True)
    finally:
        child.terminate()
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()
        (args.out / "results.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
