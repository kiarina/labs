"""Check the Spirit's composite against the probe window while history is closed."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from PIL import Image


def count_colors(path):
    # Retain a broad range for the OS window's color-space conversion.
    with Image.open(path) as image:
        colors = image.convert("RGB").getcolors(image.width * image.height)
    return {
        "blue": sum(n for n, (r, g, b) in colors if b > 125 and g > r + 30 and b > g + 48),
        "purple": sum(n for n, (r, g, b) in colors if b > 100 and r > g + 55 and b > g + 65),
        "green": sum(n for n, (r, g, b) in colors if g > 155 and g > r + 65 and g > b + 65),
    }


def run_case(app, helper, out, front):
    out.mkdir()
    modes = ("visible", "closed", "reopened")
    launcher = subprocess.Popen([
        "open", "-n", "-g", "-W", "--env", "COEXIST_WEB_CARD=1",
        "--env", f"COEXIST_HIDDEN_FRONT={front}", "--env", f"COEXIST_WEB_OUTPUT={out}",
        "--env", "COEXIST_CAPTURE_REQUESTS=1", str(app), "--args", "-NSAppSleepDisabled", "YES",
    ])
    deadline = time.monotonic() + 55
    for mode in modes:
        ready = out / f"{mode}.ready"
        while not ready.exists() or not ready.read_text().strip().isdigit():
            if launcher.poll() is not None or time.monotonic() >= deadline:
                raise RuntimeError(f"{mode} capture request missing; see {out}")
            time.sleep(.05)
        pid = ready.read_text().strip()
        wid = subprocess.check_output([str(helper), pid, "window"], text=True).strip()
        if not wid.isdigit():
            raise RuntimeError(f"cannot identify {front} window")
        partial = out / "capture.partial.png"
        subprocess.run(["screencapture", "-x", "-o", "-l", wid, str(partial)], check=True)
        partial.rename(out / f"{mode}-window.png")
    launcher.wait(timeout=15)
    report = json.loads((out / "result.json").read_text())
    if not report["pass"]:
        raise RuntimeError(report["error"])
    marks = {
        mode: {view: count_colors(out / f"{mode}-{view}.png") for view in ("card", "window")}
        for mode in modes
    }
    # Original purple page must be present while open. Only the Spirit sees
    # the fresh green edit while closed. Reopening exposes that same green.
    checks = {
        "visibleOriginal": all(marks["visible"][v]["purple"] > 1000 for v in ("card", "window")),
        "visibleNoFreshMarker": all(marks["visible"][v]["green"] == 0 for v in ("card", "window")),
        "closedSpiritSeesEdit": marks["closed"]["card"]["green"] > 1000,
        "closedWindowHidesEdit": marks["closed"]["window"]["green"] == 0,
        "closedWindowHidesOriginal": marks["closed"]["window"]["purple"] == 0,
        "foregroundVisible": all(marks[m]["window"]["blue"] > 1000 for m in modes),
        "reopenedEdit": all(marks["reopened"][v]["green"] > 1000 for v in ("card", "window")),
    }
    summary = {"pixels": marks, "checks": checks}
    (out / "pixels.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(front, json.dumps(summary), flush=True)
    return all(checks.values())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    output = args.out.resolve()
    output.mkdir(parents=True, exist_ok=False)
    helper = output / "window_event"
    source = Path(__file__).resolve().parents[1] / "input" / "window_event.swift"
    subprocess.run(["swiftc", str(source), "-o", str(helper)], check=True)
    try:
        results = [run_case(args.app.resolve(), helper, output / kind, kind)
                   for kind in ("flutter", "web")]
    finally:
        helper.unlink(missing_ok=True)
    if not all(results):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
