"""Capture the two live canvases in the probe's own macOS window. Requires Pillow."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from PIL import Image


MODES = ("compact", "expanded", "compact-return")


def window_colors(path):
    # macOS may convert sRGB to Display P3 when capturing the whole window.
    with Image.open(path) as im:
        colors = im.convert("RGB").getcolors(im.width * im.height)
    blue = sum(n for n, (r, g, b) in colors if b > 125 and g > r + 30 and b > g + 48)
    purple = sum(n for n, (r, g, b) in colors if b > 100 and r > g + 55 and b > g + 65)
    return {"bluePixels": blue, "purplePixels": purple}


def run_case(app, helper, output, with_web):
    output.mkdir(parents=True)
    process = subprocess.Popen([
        "open", "-n", "-g", "-W", "--env", f"COEXIST_WEB_CARD={int(with_web)}",
        "--env", f"COEXIST_WEB_OUTPUT={output}", "--env", "COEXIST_CAPTURE_REQUESTS=1",
        str(app), "--args", "-NSAppSleepDisabled", "YES",
    ])
    deadline = time.monotonic() + 90
    captures = {}
    while process.poll() is None and time.monotonic() < deadline:
        for mode in MODES:
            ready = output / f"{mode}.ready"
            if mode in captures or not ready.exists():
                continue
            pid = ready.read_text().strip()
            if not pid.isdigit():
                continue
            wid = subprocess.check_output([str(helper), pid, "window"], text=True).strip()
            if not wid.isdigit():
                raise RuntimeError(f"could not locate probe window for {mode}")
            partial = output / f"{mode}.partial.png"
            subprocess.run(["screencapture", "-x", "-o", "-l", wid, str(partial)], check=True)
            captures[mode] = window_colors(partial)
            partial.rename(output / f"{mode}-window.png")
            ready.unlink()
        time.sleep(.08)
    process.wait(timeout=2)
    raw = json.loads((output / "result.json").read_text())
    if not raw["pass"] or len(captures) != len(MODES):
        raise RuntimeError(raw)
    (output / "window-colors.json").write_text(json.dumps(captures, indent=2) + "\n")
    for mode, marks in captures.items():
        if marks["bluePixels"] < 1000 or (marks["purplePixels"] > 1000) != with_web:
            raise RuntimeError(f"{mode} window is missing the expected page colors: {marks}")
    print(output.name, json.dumps(captures, ensure_ascii=False))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True, help="new output directory")
    args = parser.parse_args()
    output = args.out.resolve()
    output.mkdir(parents=True, exist_ok=False)
    helper = output / "window_event"
    source = Path(__file__).resolve().parents[1] / "input" / "window_event.swift"
    subprocess.run(["swiftc", str(source), "-o", str(helper)], check=True)
    try:
        for name, web in [("light", False), ("web", True)]:
            run_case(args.app.resolve(), helper, output / name, web)
    finally:
        helper.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
