"""Measure cold-start conditions as found. Reads lock state, never changes it."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess

from mac_render import check_kind


def lock_state():
    raw = subprocess.check_output(["ioreg", "-n", "Root", "-d1", "-a"])
    root = plistlib.loads(raw)
    if isinstance(root, list):
        root = root[0]
    return [
        {"on_console": bool(row.get("kCGSSessionOnConsoleKey")),
         "locked": bool(row.get("CGSSessionScreenIsLocked", False))}
        for row in root.get("IOConsoleUsers", []) if row.get("kCGSSessionOnConsoleKey")
    ]


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--app", required=True, type=Path)
    p.add_argument("--out", required=True, type=Path)
    p.add_argument("--modes", nargs="+", choices=["ordered-out", "transparent"], default=["ordered-out"])
    p.add_argument("--kinds", nargs="+", choices=["widget", "web", "world"], default=["widget", "web", "world"])
    args = p.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    share = args.out / "shared"
    share.mkdir()
    exe = args.app.resolve() / "Contents/MacOS/spirit_canvas"
    results = {"macOS": subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip(), "conditions": []}
    for mode in args.modes:
        for kind in args.kinds:
            trial = {"mode": mode, "kind": kind, "before": lock_state()}
            try:
                trial["measurement"] = check_kind(exe, args.out, mode, kind, share)
            except (OSError, RuntimeError) as e:
                trial["error"] = str(e)
            trial["after"] = lock_state()
            results["conditions"].append(trial)
            (args.out / "measurements.json").write_text(json.dumps(results, indent=2) + "\n")
            print(mode, kind, trial.get("error", "measured"), flush=True)
