"""Open saved lab scenes from a separate HTTP origin on an iOS Simulator.

Use a running virtual_device_probe.dart built with CONTROL_PORT. Requires
Xcode's simctl and Pillow. Only the three named scene files are served.
"""
import argparse
import hashlib
import io
import json
import subprocess
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from PIL import Image, ImageChops, ImageCms, ImageStat


def digest(content):
    return hashlib.sha256(content).hexdigest()


def request(port, path, data=None):
    payload = None if data is None else json.dumps(data).encode()
    req = Request(f"http://127.0.0.1:{port}{path}", data=payload,
                  headers={"Content-Type": "application/json"})
    with urlopen(req, timeout=30) as response:
        return response.read()


def read_image(data):
    with Image.open(io.BytesIO(data)) as image:
        rgb = image.convert("RGB")
        if profile := image.info.get("icc_profile"):
            rgb = ImageCms.profileToProfile(rgb, ImageCms.ImageCmsProfile(io.BytesIO(profile)),
                                            ImageCms.createProfile("sRGB"))
        return rgb


def marker_mask(image, world):
    # The world material is lit. Select the edited mint hue through its
    # lighting gradient. The two flat scenes use the exact fixture color.
    data = image.tobytes()
    palette = zip(data[::3], data[1::3], data[2::3])
    if world:
        bits = bytes(255 if g > r + 24 and b > r + 12 and g > b + 8 else 0 for r, g, b in palette)
    else:
        bits = bytes(255 if max(abs(r - 34), abs(g - 215), abs(b - 152)) <= 10 else 0 for r, g, b in palette)
    return Image.frombytes("L", image.size, bits)


def compare(capture, screen, world):
    # A device screenshot includes system insets and is in device pixels.
    # Match width, then register the vertical inset by whole-image error.
    # Only the translated crop is compared; the aspect ratio is unchanged.
    scaled = screen.resize((capture.width, round(screen.height * capture.width / screen.width)),
                           Image.Resampling.LANCZOS)
    if scaled.height < capture.height:
        raise ValueError(f"screen {screen.size} does not cover capture {capture.size}")
    def crop(y):
        return scaled.crop((0, y, capture.width, y + capture.height))
    def error(y):
        delta = ImageChops.difference(capture, crop(y)).resize((48, 48), Image.Resampling.BOX)
        return sum(ImageStat.Stat(delta).mean) / 3
    top = min(range(scaled.height - capture.height + 1), key=error)
    visible = crop(top)
    a, b = marker_mask(capture, world), marker_mask(visible, world)
    intersection = ImageChops.darker(a, b).histogram()[255]
    union = ImageChops.lighter(a, b).histogram()[255]
    return {"capture_size": capture.size, "screen_size": screen.size,
            "screen_pixels_per_capture_pixel": round(screen.width / capture.width, 4),
            "screen_crop_top_after_rescaling": top, "rgb_mean_absolute_error": round(error(top), 3),
            "capture_marker_pixels": a.histogram()[255], "screen_marker_pixels_after_rescaling": b.histogram()[255],
            "capture_marker_bounds": a.getbbox(), "screen_marker_bounds_after_rescaling": b.getbbox(),
            "marker_iou": round(intersection / union, 4) if union else 0}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--udid", required=True)
    p.add_argument("--port", required=True, type=int, help="dedicated iOS app control port")
    p.add_argument("--scenes", required=True, type=Path, help="directory of the renderer-saved files")
    p.add_argument("--out", required=True, type=Path)
    args = p.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    paths = {f"/{name}.json": (args.scenes / f"{name}.json").read_bytes() for name in ("widget", "web", "world")}
    gets = []
    class SavedScenes(BaseHTTPRequestHandler):
        def do_GET(self):
            content = paths.get(self.path)
            if content is None:
                self.send_error(404)
                return
            gets.append({"path": self.path, "sha256": digest(content), "bytes": len(content)})
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(content)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(content)

        def log_message(self, *args):
            pass

    initial = json.loads(request(args.port, "/state"))
    assert initial["revision"] is None and initial["name"] is None, "use a fresh app process"
    report = {"initial_state": initial, "gets": gets, "scenes": {}}
    with ThreadingHTTPServer(("127.0.0.1", 0), SavedScenes) as origin:
        thread = Thread(target=origin.serve_forever, daemon=True)
        thread.start()
        try:
            for path, original in paths.items():
                name = Path(path).stem
                scene = json.loads(original)
                # The client fetches from this origin. The probe driver
                # submits only the URL, never a reconstructed scene.
                before = len(gets)
                request(args.port, "/open", {"url": f"http://127.0.0.1:{origin.server_port}{path}"})
                assert len(gets) == before + 1 and gets[-1]["path"] == path, gets[before:]
                returned = request(args.port, "/scene")
                assert json.loads(returned) == scene, f"{name}: scene changed on reopen"
                (args.out / f"{name}-restored.json").write_bytes(returned)
                end = time.monotonic() + 18
                while True:
                    try:
                        image = request(args.port, "/shot")
                    except HTTPError as e:
                        if e.code != 409 or time.monotonic() >= end:
                            raise
                        time.sleep(.25)  # The screen or platform view is still mounting.
                        continue
                    captured = read_image(image)
                    if marker_mask(captured, name == "world").histogram()[255] > 150:
                        break
                    if time.monotonic() >= end:
                        raise AssertionError(f"{name}: expected edit marker not painted")
                    time.sleep(.25)
                (args.out / f"{name}-canvas.png").write_bytes(image)
                screen_path = args.out / f"{name}-screen.png"
                subprocess.run(["xcrun", "simctl", "io", args.udid, "screenshot", str(screen_path)], check=True)
                pixels = compare(captured, read_image(screen_path.read_bytes()), name == "world")
                state = json.loads(request(args.port, "/state"))
                assert state["name"] == scene["name"] and state["revision"] == scene["state"]["revision"] == 2
                if name == "web":
                    assert state["webStates"]["page"]["revision"] == state["revision"]
                report["scenes"][name] = {"saved_sha256":digest(original), "scene_equal":True,
                                          "revision":scene["state"]["revision"], "state":state, "pixels":pixels}
                (args.out/"ios.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
                print(name, pixels, flush=True)
                assert pixels["capture_marker_pixels"] > 150 and pixels["marker_iou"] > .90, (name, pixels)
        finally:
            origin.shutdown()
            thread.join()


if __name__ == "__main__":
    main()
