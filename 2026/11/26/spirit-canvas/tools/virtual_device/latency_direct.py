"""Time cold and connected renders over a persistent loopback HTTP connection."""
import argparse
import hashlib
import http.client
import json
import os
from pathlib import Path
import platform
import socket
import statistics
import subprocess
import time

from mac_render import pixels


KINDS = ("widget", "web", "world")


def elapsed_ms(start, end):
    return round((end - start) / 1_000_000, 3)


def request(conn, method, path, data=None):
    body = json.dumps(data).encode() if data is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    conn.request(method, path, body=body, headers=headers)
    response = conn.getresponse()
    payload = response.read()
    arrived = time.perf_counter_ns()  # before decoding JSON, PNG, or computing the digest
    return response.status, payload, arrived


def render(conn, kind, revision, iteration, start, out):
    submitted = time.perf_counter_ns()
    status, reply, edit_returned = request(
        conn, "POST", "/edit", {"kind": kind, "revision": revision}
    )
    if status != 200:
        raise RuntimeError(f"edit returned {status}: {reply[:200]}")
    ack = json.loads(reply)
    assert (ack["name"], ack["revision"]) == (kind, revision)
    if ack["window"]["ordered"] or ack["window"]["onScreenLayer0Count"] or ack["warm"]:
        raise AssertionError("expected a never-ordered window without a frame pump")
    expected, old = ("red", "green") if revision == 1 else ("green", "red")
    attempts = []
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        shot_sent = time.perf_counter_ns()
        status, png, arrived = request(conn, "GET", "/shot")
        attempt = {
            "status": status,
            "sentSinceSpawnMs": elapsed_ms(start, shot_sent),
            "arrivedSinceSpawnMs": elapsed_ms(start, arrived),
            "shotResponseMs": elapsed_ms(shot_sent, arrived),
        }
        if status == 200:
            counts = pixels(png)
            attempt.update(counts)
            match = counts["size"] == [800, 600] and counts[expected] > 500 and counts[old] < 100
        else:
            attempt["error"] = png[:240].decode(errors="replace")
            match = False
        attempts.append(attempt)
        if match:
            if out is not None:
                (out / f"{kind}-{iteration}-r{revision}.png").write_bytes(png)
            return {
                "iteration": iteration, "revision": revision,
                "submitSinceSpawnMs": elapsed_ms(start, submitted),
                "editAckSinceSpawnMs": elapsed_ms(start, edit_returned),
                "validPngSinceSpawnMs": elapsed_ms(start, arrived),
                "editResponseMs": elapsed_ms(submitted, edit_returned),
                "editToValidPngMs": elapsed_ms(submitted, arrived),
                "editAckToValidPngMs": elapsed_ms(edit_returned, arrived),
                "sha256": hashlib.sha256(png).hexdigest(), "pngBytes": len(png),
                "attempts": attempts,
            }
        # Retry immediately after validation, as in the WebRTC measurement.
    raise RuntimeError(f"{kind} revision {revision}: no matching image; {attempts}")


def run_one(exe, out, kind, trial, repeats, images):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    env = {**os.environ, "CONTROL_PORT": str(port), "VIRTUAL_WINDOW_MODE": "ordered-out",
           "VIRTUAL_PUMP": "none", "NO_SPIRIT": "1"}
    env.pop("VIRTUAL_SAVE_DIR", None)
    log = out / f"{kind}-{trial}-engine.log"
    with log.open("wb") as stdout:
        start = time.perf_counter_ns()
        proc = subprocess.Popen([str(exe), "-NSAppSleepDisabled", "YES"],
                                env=env, stdout=stdout, stderr=stdout)
        spawned = time.perf_counter_ns()
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=15)
        try:
            failures = 0
            while time.perf_counter_ns() - start < 25_000_000_000:
                if proc.poll() is not None:
                    raise RuntimeError(f"renderer exited {proc.returncode}: {log}")
                try:
                    status, body, ready = request(conn, "GET", "/state")
                    if status != 200 or json.loads(body)["pid"] != proc.pid:
                        raise RuntimeError(f"unexpected listener: {status}, {body[:200]}")
                    break
                except OSError:
                    conn.close()
                    failures += 1
                    time.sleep(.01)
            else:
                raise RuntimeError(f"no ready response within 25 s: {log}")
            addr = conn.sock.getsockname()
            edits = []
            for n in range(1 + repeats):
                revision = 1 + ((trial + n) % 2)
                edits.append(render(conn, kind, revision, n, start, images if trial == n == 0 else None))
                if conn.sock is None or conn.sock.getsockname() != addr:
                    raise RuntimeError("the persistent HTTP connection changed")
            return {
                "kind": kind, "trial": trial, "pid": proc.pid, "failedReadyPolls": failures,
                "processStartCallMs": elapsed_ms(start, spawned),
                "spawnToApiReadyMs": elapsed_ms(start, ready),
                "editOperations": edits,
            }
        finally:
            conn.close()
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()


def stats(values):
    return {"n": len(values), "median": round(statistics.median(values), 3),
            "min": min(values), "max": max(values)}


def summary(runs, kinds):
    result = {}
    for kind in kinds:
        group = [run for run in runs if run["kind"] == kind]
        cold = [run["editOperations"][0] for run in group]
        warm = [op for run in group for op in run["editOperations"][1:]]
        result[kind] = {
            "spawnToApiReadyMs": stats([run["spawnToApiReadyMs"] for run in group]),
            "spawnToFirstValidPngMs": stats([op["validPngSinceSpawnMs"] for op in cold]),
            "spawnToColdEditAckMs": stats([op["editAckSinceSpawnMs"] for op in cold]),
            "coldEditAckToValidPngMs": stats([op["editAckToValidPngMs"] for op in cold]),
            "warmEditAckToValidPngMs": stats([op["editAckToValidPngMs"] for op in warm]),
            "coldEditResponseMs": stats([op["editResponseMs"] for op in cold]),
            "coldEditToValidPngMs": stats([op["editToValidPngMs"] for op in cold]),
            "warmEditResponseMs": stats([op["editResponseMs"] for op in warm]),
            "warmEditToValidPngMs": stats([op["editToValidPngMs"] for op in warm]),
            "coldCaptureAttempts": stats([len(op["attempts"]) for op in cold]),
            "warmCaptureAttempts": stats([len(op["attempts"]) for op in warm]),
        }
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path, help="new directory")
    parser.add_argument("--trials", type=int, default=6, help="fresh processes per kind")
    parser.add_argument("--repeat", type=int, default=4, help="further edits per process")
    parser.add_argument("--kinds", nargs="+", choices=KINDS, default=KINDS)
    args = parser.parse_args()
    if args.trials < 1 or args.repeat < 1:
        parser.error("both --trials and --repeat must be positive")
    exe = args.app.resolve() / "Contents/MacOS/spirit_canvas"
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    images = out / "images"
    images.mkdir()
    runs = []
    kinds = tuple(args.kinds)
    result = {
        "environment": {"os": platform.mac_ver()[0], "cpu": subprocess.check_output(
            ["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip(),
            "appExecutableSha256": hashlib.sha256(exe.read_bytes()).hexdigest(),
            "appFrameworkSha256": hashlib.sha256((
                args.app / "Contents/Frameworks/App.framework/App").read_bytes()).hexdigest(),
            "mode": "ordered-out", "framePump": False, "saves": False,
            "network": "one persistent HTTP/1.1 socket per process, loopback"},
        "readyPollGapMs": 10, "captureRetryGapMs": 0, "runs": runs,
    }
    try:
        for trial in range(args.trials):
            # Rotate the first kind, so a time-dependent load is less likely
            # to affect just one type of scene.
            rotation = trial % len(kinds)
            for kind in kinds[rotation:] + kinds[:rotation]:
                run = run_one(exe, out, kind, trial, args.repeat, images)
                runs.append(run)
                print(kind, trial + 1, "ready", run["spawnToApiReadyMs"], "ms, first PNG",
                      run["editOperations"][0]["validPngSinceSpawnMs"], "ms", flush=True)
                (out / "direct.json").write_text(json.dumps(result, indent=2) + "\n")
        result["summary"] = summary(runs, kinds)
    finally:
        (out / "direct.json").write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
