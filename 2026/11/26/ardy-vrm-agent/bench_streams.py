"""Measures several avatars generating at once (AVATARS=n) through the app's
control API: how often playback waits for generation, and how long a motion
change takes to show while the other streams keep generating.

    AVATARS=5 AGENT=0 CONTROL_PORT=18795 mise run run   # in another terminal
    python3 bench_streams.py 18795 --steady 20 --changes 60 --every 1.2

Phases, after every stream has motion:
  steady   no prompt changes; each stream only extends its motion (append)
  changes  every --every seconds the next stream (round robin) gets a new
           prompt (branch from one second ahead), while the others append
Prints one JSON object per phase.
"""

import argparse
import json
import statistics
import sys
import time
import urllib.request

PROMPTS = [
    "A person waves with the right hand.",
    "A person walks forward slowly.",
    "A person jumps with both arms raised.",
    "A person dances energetically.",
    "A person sits down and rests.",
    "A person stretches both arms over the head.",
    "A person claps both hands.",
    "A person stands idle.",
]


def get(base, path):
    with urllib.request.urlopen(base + path, timeout=30) as r:
        return r.read()


def post(base, path, text):
    req = urllib.request.Request(base + path, data=text.encode(), method="POST")
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read()


def status(base):
    return json.loads(get(base, "/status"))


def snapshot(s):
    return [
        {
            "stalls": st["stalls"],
            "stallSeconds": float(st["stallSeconds"]),
            "records": len(st["records"]),
            "all": len(st["all"]),
        }
        for st in s["streams"]
    ]


def pct(values, p):
    if not values:
        return None
    values = sorted(values)
    k = min(len(values) - 1, max(0, round(p / 100 * (len(values) - 1))))
    return values[k]


def summarize(name, seconds, before, after_status):
    after = snapshot(after_status)
    streams = after_status["streams"]
    stalls = [a["stalls"] - b["stalls"] for a, b in zip(after, before)]
    stall_s = [a["stallSeconds"] - b["stallSeconds"] for a, b in zip(after, before)]
    gen_ms, queue_ms, visible_ms = [], [], []
    for st, b in zip(streams, before):
        for r in st["all"][b["all"] :] if len(st["all"]) >= b["all"] else st["all"]:
            t = r.get("timingsMs") or {}
            if t.get("total") is not None:
                gen_ms.append(t["total"])
            if r.get("queueMs") is not None:
                queue_ms.append(r["queueMs"])
        for r in st["records"][b["records"] :]:
            if r["mode"] == "branch" and r.get("visibleMs") is not None:
                visible_ms.append(r["visibleMs"])
    generated_s = len(gen_ms) * 2.0  # 40 frames at 20 FPS per generation
    return {
        "phase": name,
        "seconds": seconds,
        "streams": len(streams),
        "fps": after_status["fps"],
        "stallsPerStream": stalls,
        "stallSecondsPerStream": [round(x, 2) for x in stall_s],
        "generations": len(gen_ms),
        "motionSecondsPerWallSecond": round(generated_s / seconds, 2),
        "genMs": {
            "median": round(statistics.median(gen_ms)) if gen_ms else None,
            "p90": round(pct(gen_ms, 90)) if gen_ms else None,
        },
        "queueMs": {
            "median": round(statistics.median(queue_ms)) if queue_ms else None,
            "p90": pct(queue_ms, 90),
            "max": max(queue_ms) if queue_ms else None,
        },
        "visibleMs": {
            "n": len(visible_ms),
            "median": round(statistics.median(visible_ms)) if visible_ms else None,
            "p90": pct(visible_ms, 90),
            "max": max(visible_ms) if visible_ms else None,
        },
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("port", type=int)
    ap.add_argument("--steady", type=float, default=20)
    ap.add_argument("--changes", type=float, default=60)
    ap.add_argument("--every", type=float, default=1.2)
    args = ap.parse_args()
    base = f"http://127.0.0.1:{args.port}"

    while status(base)["status"] != "ready":
        time.sleep(1)
    # Wait until every stream has motion and has played a little.
    while True:
        s = status(base)
        if all(st["frameCount"] > 0 and float(st["playhead"]) > 40 for st in s["streams"]):
            break
        time.sleep(1)

    before = snapshot(status(base))
    time.sleep(args.steady)
    print(json.dumps(summarize("steady", args.steady, before, status(base))))
    sys.stdout.flush()

    n = len(status(base)["streams"])
    before = snapshot(status(base))
    start = time.time()
    k = 0
    while time.time() - start < args.changes:
        post(base, f"/motion?stream={k % n}", PROMPTS[(k * 3 + k // n) % len(PROMPTS)])
        k += 1
        time.sleep(args.every)
    time.sleep(3)  # let the last changes reach playback
    print(json.dumps(summarize("changes", time.time() - start, before, status(base))))


if __name__ == "__main__":
    main()
