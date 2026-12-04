"""Render with the disposable, non-activating macOS probe; requires Pillow."""
import argparse
import contextlib
from io import BytesIO
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from PIL import Image


def fetch(port, path, payload=None):
    req = Request(f"http://127.0.0.1:{port}{path}",
                  data=json.dumps(payload).encode() if payload is not None else None,
                  headers={"Content-Type": "application/json"})
    try:
        with urlopen(req, timeout=12) as res:
            return res.read()
    except HTTPError as exc:
        raise RuntimeError(exc.read().decode(errors="replace")) from exc


def api(port, path, payload=None):
    return json.loads(fetch(port, path, payload))


@contextlib.contextmanager
def renderer(exe, directory, mode, warm=False):
    directory.mkdir(parents=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    env = {**os.environ, "CONTROL_PORT": str(port), "VIRTUAL_WINDOW_MODE": mode,
           "VIRTUAL_PUMP": "warm" if warm else "none", "VIRTUAL_SAVE_DIR": str(directory / "saved")}
    with (directory / "engine.log").open("wb") as log:
        process = subprocess.Popen([str(exe), "-NSAppSleepDisabled", "YES"], env=env, stdout=log, stderr=log)
        try:
            end = time.monotonic() + 25
            while time.monotonic() < end:
                if process.poll() is not None:
                    raise RuntimeError(f"renderer exited {process.returncode}")
                try:
                    initial = api(port, "/state")
                    if initial["pid"] == process.pid:
                        break
                except OSError:
                    pass
                time.sleep(.1)
            else:
                raise RuntimeError("renderer did not listen")
            yield port
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def pixels(data):
    with Image.open(BytesIO(data)) as image:
        w, h = image.size
        colors = image.convert("RGB").getcolors(w * h)
        red = sum(n for n, (r, g, b) in colors if r > 60 and r > g * 1.35 and r > b * 1.35)
        green = sum(n for n, (r, g, b) in colors if g > 65 and g > r * 1.3 and g > b * 1.12)
        return {"size": [w, h], "red": red, "green": green}


def capture(port, directory, revision, label):
    expected, old = ("red", "green") if revision == 1 else ("green", "red")
    last = {}
    end = time.monotonic() + 4
    while time.monotonic() < end:
        try:
            data = fetch(port, "/shot")
            last = pixels(data)
            (directory / f"{label}.png").write_bytes(data)
            if last[expected] > 500 and last[old] < 100:
                return {"match": True, **last}
        except (RuntimeError, OSError) as error:
            last = {"error": str(error)}
        time.sleep(.22)
    return {"match": False, **last}


def check_kind(exe, out, mode, kind, share):
    directory = out / f"{mode}-{kind}"
    run = {}
    with renderer(exe, directory, mode) as port:
        run["cold"] = api(port, "/state")
        for revision in [1, 2]:
            api(port, "/edit", {"kind": kind, "revision": revision})
            if revision == 2:
                published = share / f"{kind}.json"
                saved = directory / "saved" / f"{kind}.json"
                if not published.exists() or saved.read_bytes() != published.read_bytes():
                    tmp = share / f"{kind}-{port}.tmp"
                    shutil.copyfile(saved, tmp)
                    tmp.replace(published)
            run[f"r{revision}"] = capture(port, directory, revision, f"r{revision}")
            run[f"r{revision}State"] = api(port, "/state")
            if not run[f"r{revision}"]["match"]:
                api(port, "/pump", {"warm": True})
                run[f"r{revision}Warm"] = capture(port, directory, revision, f"r{revision}-warm")
                run[f"r{revision}WarmState"] = api(port, "/state")
    reopened = out / f"{mode}-{kind}-reopen"
    with renderer(exe, reopened, mode, warm=True) as port:
        scene = json.loads((share / f"{kind}.json").read_text())
        api(port, "/scene", scene)
        run["reopen"] = capture(port, reopened, 2, "reopened")
        run["reopenState"] = api(port, "/state")
        run["sameSavedScene"] = scene == api(port, "/scene")
    return run


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--share", required=True, type=Path)
    parser.add_argument("--modes", nargs="+", default=["ordered-out"], choices=["ordered-out", "transparent"])
    parser.add_argument("--kinds", nargs="+", default=["widget", "web", "world"], choices=["widget", "web", "world"])
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    share = args.share.resolve()
    share.mkdir(parents=True, exist_ok=True)
    exe = args.app.resolve() / "Contents/MacOS/spirit_canvas"
    for mode in args.modes:
        for kind in args.kinds:
            try:
                result = check_kind(exe, out, mode, kind, share)
            except (RuntimeError, OSError) as err:
                result = {"error": str(err)}
            (out / f"{mode}-{kind}.json").write_text(json.dumps(result, indent=2) + "\n")
            print(mode, kind, {k: v.get("match") if isinstance(v, dict) else v
                               for k, v in result.items() if "State" not in k and k != "cold"}, flush=True)


if __name__ == "__main__":
    main()
