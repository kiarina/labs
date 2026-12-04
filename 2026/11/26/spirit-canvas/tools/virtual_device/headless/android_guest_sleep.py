"""Compare a live WebView update with pixels after sleeping only a disposable Android guest."""

import argparse
import json
import time
from pathlib import Path

from android_canvas import Guest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--adb", type=Path, required=True)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    folder = args.out.resolve()
    folder.mkdir(parents=True, exist_ok=False)
    guest = Guest(args.adb, args.serial, args.port, folder)
    result = {"phases": []}

    def record(phase):
        result["phases"].append(
            {
                "name": phase,
                "clock": guest.adb("shell", "date", "+%H:%M:%S"),
                "pids": guest.adb(
                    "shell", "sh", "-c", f"'pidof {guest.package} || true'"
                ),
                "power": [
                    line.strip()
                    for line in guest.adb("shell", "dumpsys", "power").splitlines()
                    if "mWakefulness=" in line
                ],
            }
        )
        (folder / "measure.json").write_text(json.dumps(result, indent=2) + "\n")

    guest.wait_for_page()
    result["before"] = guest.capture("before")
    record("before sleep")
    try:
        guest.adb("shell", "input", "keyevent", "KEYCODE_SLEEP")
        time.sleep(1)
        record("sleep requested")
        if not any(
            "Asleep" in line or "Dozing" in line
            for line in result["phases"][-1]["power"]
        ):
            raise RuntimeError("guest display did not enter sleep")
        result["editedDom"] = guest.tool(
            "canvas_web_eval",
            {
                "id": "web",
                "js": "document.body.style.backgroundColor='#0055e1';getComputedStyle(document.body).backgroundColor",
            },
            timeout=8,
        )
        record("DOM edited")
        result["asleep"] = guest.capture("asleep", timeout=8)
        record("captured asleep")
    except (OSError, RuntimeError, ValueError, KeyError) as exc:
        result["sleepError"] = repr(exc)
        record("sleep or capture failed")
    finally:
        guest.adb("shell", "input", "keyevent", "KEYCODE_WAKEUP")
        guest.adb("shell", "wm", "dismiss-keyguard")
        time.sleep(1)
        record("awake")
        try:
            result["awake"] = guest.capture("awake", timeout=5)
        except (OSError, RuntimeError, ValueError, KeyError) as exc:
            result["wakeError"] = repr(exc)
        record("finished")
    print(json.dumps(result), flush=True)


if __name__ == "__main__":
    main()
