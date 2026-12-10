#!/usr/bin/env python3
"""qwentts.cpp (Qwen3-TTS 1.7B Base BF16, CUDA) and Irodori-TTS v5 (speech.cpp, Vulkan) on one NVIDIA GPU, as an
inference node that offers both engines would hold them: the GPU memory in use after each is loaded and has spoken,
and how fast each makes speech alone and while the other is making speech at the same time.

    uv run coexist.py --ref voice.wav --ref-text "its words"
    # QWENTTS_SERVER, QWENTTS_TALKER, QWENTTS_CODEC as for conversation.py; SPEECH_BIN for speech.cpp
"""

from __future__ import annotations

import argparse
import json
import subprocess
import threading
import time

import numpy as np

from conversation import Qwentts
from worker import HERE, Worker

TEXT = "えっとね、明日の予定だけど、午前中は打ち合わせがいくつか入っていて、お昼からは空いてるよ。午後に行くなら、夕方の少し前がちょうどいいと思う。"


def gpu_gb() -> float:
    out = subprocess.run(["nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits"],
                         capture_output=True, text=True).stdout
    return round(float(out.split()[0]) / 1024, 2)


def qwentts_say(q: Qwentts, seed: int) -> dict:
    pcm, t0 = [], time.perf_counter()
    first = {}

    def on(t, p):
        first.setdefault("t", t - t0)
        pcm.append(p)

    q._stream(TEXT, seed, on)
    seconds = sum(len(p) for p in pcm) / q.rate
    total = time.perf_counter() - t0
    return {"engine": "qwentts", "first_s": round(first["t"], 3), "rtf": round(total / seconds, 3)}


def irodori_say(w: Worker, seed: int, steps: int) -> dict:
    a = w.say(TEXT, voice="v", seed=seed, steps=steps)
    seconds = len(a.audio) / w.sample_rate
    total = a.chunks[-1][0] - a.sent
    return {"engine": f"irodori-v5-steps{steps}", "first_s": round(a.first - a.sent, 3), "rtf": round(total / seconds, 3)}


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--ref", required=True)
    p.add_argument("--ref-text", required=True)
    p.add_argument("--seeds", type=int, nargs="*", default=[42, 43, 44])
    args = p.parse_args()
    memory = {"baseline": gpu_gb()}
    q = Qwentts(args.ref, args.ref_text)
    memory["qwentts_loaded"] = gpu_gb()
    w = Worker("irodori-tts-v5", {"v": args.ref})
    w.say("こんにちは。", voice="v", seed=0, steps=20)
    memory["both_loaded"] = gpu_gb()
    rows = []
    for seed in args.seeds:
        rows.append({"mode": "alone", **qwentts_say(q, seed)})
        for steps in (40, 20):
            rows.append({"mode": "alone", **irodori_say(w, seed, steps)})
        for steps in (40, 20):  # both at once
            results, peak = {}, [0.0]
            stop = threading.Event()

            def watch():
                while not stop.is_set():
                    peak[0] = max(peak[0], gpu_gb())
                    time.sleep(0.2)

            threads = [threading.Thread(target=lambda: results.__setitem__("q", qwentts_say(q, seed))),
                       threading.Thread(target=lambda: results.__setitem__("i", irodori_say(w, seed, steps))),
                       threading.Thread(target=watch)]
            for t in threads:
                t.start()
            for t in threads[:2]:
                t.join()
            stop.set()
            threads[2].join()
            for r in results.values():
                rows.append({"mode": f"together-with-steps{steps}", "peak_gpu_gb": round(peak[0], 2), **r})
        for r in rows[-7:]:
            print(json.dumps(r, ensure_ascii=False), flush=True)
    print(json.dumps(memory), flush=True)
    (HERE / "output" / "coexist.json").write_text(json.dumps({"memory": memory, "rows": rows}, ensure_ascii=False, indent=2))
    w.close()
    q.close()


if __name__ == "__main__":
    main()
