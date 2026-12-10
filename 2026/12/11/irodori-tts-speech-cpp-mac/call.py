#!/usr/bin/env python3
"""Spirits Garden's call speech on Irodori-TTS v5 through `speech worker`, as the PyTorch lab simulated it
(2026/12/10/irodori-tts-v5-small-mac `call.py`, copied): a transcript that arrives a few characters at a time, cut into
spans by the app's rule, each span one request, the spans played back to back. A span is sent as soon as it is cut;
the worker answers its requests one at a time, in order.

Also two calls at once (`--two`: one worker shared by both, or one worker each) and the barge-in (`interrupt.py`).

    uv run call.py --voice owner=path/owner.voice.gguf
"""

from __future__ import annotations

import argparse
import json
import math
import queue
import re
import threading
import time

import numpy as np
import soundfile as sf

from worker import HERE, Worker

TEXTS = {
    "short": "うん、今日はいい天気ですね。少し散歩してから、駅前のカフェでコーヒーを飲みませんか？",
    "long": "そうだね、昨日の話の続きだけど、駅前のカフェは朝の八時から開いているよ。"
            "混む前に行くなら、少し早めに出たほうがいいかもしれないね。どうする？",
}
INTERVAL = 0.13
HOLDS = [0.0, 0.5, 1.0]
STYLE = "親しい相手との自然な会話。落ち着いたテンポで、やわらかく話す。"
CONFIGS = {
    "v5-mf": ("irodori-tts-v5-mf", {}),
    "v5-steps20": ("irodori-tts-v5", {"steps": 20}),
    "v5-steps40": ("irodori-tts-v5", {}),
}


def boundary(text: str, closed: bool) -> int:
    """voice_clone_tts `spanEnd` for unspaced text with the default `SpanRule`."""
    for match in re.finditer(r"[、。！？!?.,;:]\s*", text):
        if match.end() >= 8:
            return match.end()
    if len(text) >= 24:
        return 24
    return len(text) if closed else 0


def produce(case: str, schedule: str, start: float, push) -> None:
    text = TEXTS[case]
    if schedule == "full":
        push(text)
    elif schedule == "recorded":
        cadence = json.loads((HERE / "schedules.json").read_text())["ja"]
        cursor = 0
        for item in cadence["arrivals"]:
            time.sleep(max(0.0, start + item["t"] - time.perf_counter()))
            through = min(len(text), math.ceil(len(text) * item["fraction"]))
            if through > cursor:
                push(text[cursor:through])
                cursor = through
        if cursor < len(text):
            push(text[cursor:])
    else:
        for i, ch in enumerate(text):
            if schedule == "pause" and i == len(text) * 2 // 3:
                time.sleep(2.0)
            push(ch)
            time.sleep(INTERVAL)


def starvation(arrivals, sr, hold):
    start = arrivals[0][0] + hold
    play_end, gaps = start, 0.0
    for at, samples in arrivals:
        if at > play_end:
            if at - play_end >= 0.02:
                gaps += at - play_end
            play_end = at
        play_end += samples / sr
    return start, gaps


def speak_call(worker: Worker, voice: str, case: str, schedule: str, seed: int, options: dict, start: float):
    """Runs one call's reply; returns its answers in order and the start time."""
    spans: queue.Queue = queue.Queue()
    state = {"text": "", "cursor": 0, "closed": False}
    lock = threading.Lock()

    def cut():
        while True:
            n = boundary(state["text"][state["cursor"]:], state["closed"])
            if not n:
                return
            spans.put(state["text"][state["cursor"]: state["cursor"] + n])
            state["cursor"] += n

    def push(piece):
        with lock:
            state["text"] += piece
            cut()

    def producer():
        time.sleep(max(0.0, start - time.perf_counter()))
        produce(case, schedule, start, push)
        with lock:
            state["closed"] = True
            cut()
        spans.put(None)

    threading.Thread(target=producer, daemon=True).start()
    answers = []
    while (piece := spans.get()) is not None:
        answers.append(worker.synthesize(piece, voice=voice, instructions=STYLE, seed=seed, **options))
    for a in answers:
        a.done.wait()
    return answers


def summarize(answers, sr, start) -> dict:
    ordered, ready = [], 0.0
    for a in answers:
        for at, pcm in a.chunks:
            at = max(at - start, ready)
            ordered.append((at, len(pcm)))
        ready = ordered[-1][0] if ordered else ready
    row = {"spans": len(answers), "first_pcm_s": round(ordered[0][0], 3),
           "audio_s": round(sum(s for _, s in ordered) / sr, 2)}
    for hold in HOLDS:
        begin, gaps = starvation(ordered, sr, hold)
        row[f"hold_{hold:g}"] = {"start_s": round(begin, 3), "starvation_s": round(gaps, 3)}
    return row


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--voice", action="append", required=True, help="NAME=FILE; two for --two.")
    p.add_argument("--configs", nargs="*", default=list(CONFIGS))
    p.add_argument("--cases", nargs="*", default=["short", "long"])
    p.add_argument("--schedules", nargs="*", default=["ordinary", "recorded", "pause"])
    p.add_argument("--seeds", type=int, nargs="*", default=[42, 43, 44])
    p.add_argument("--two", action="store_true", help="Two calls at once (long replies, two voices).")
    p.add_argument("--offsets", type=float, nargs="*", default=[0.0, 1.0])
    args = p.parse_args()
    voices = dict(v.split("=", 1) for v in args.voice)
    names = list(voices)

    rows = []
    for config in args.configs:
        model, options = CONFIGS[config]
        if not args.two:
            worker = Worker(model, voices)
            worker.say("こんにちは。", voice=names[0], instructions=STYLE, seed=0, **options)  # warm-up
            out_dir = HERE / "output" / f"call-{config}"
            out_dir.mkdir(parents=True, exist_ok=True)
            for seed in args.seeds:
                for case in args.cases:
                    for schedule in (["full"] if seed == args.seeds[0] else []) + args.schedules:
                        start = time.perf_counter() + 0.05
                        answers = speak_call(worker, names[0], case, schedule, seed, options, start)
                        row = {"config": config, "case": case, "schedule": schedule, "seed": seed,
                               **summarize(answers, worker.sample_rate, start)}
                        rows.append(row)
                        print(json.dumps(row, ensure_ascii=False), flush=True)
                        audio = np.concatenate([a.audio for a in answers])
                        sf.write(out_dir / f"{case}-{schedule}-s{seed}.wav", audio, worker.sample_rate, subtype="PCM_16")
            worker.close()
            continue
        # Two calls: one worker shared (its requests run one at a time, in the order they come), or one each.
        for sharing in ("shared", "separate"):
            workers = [Worker(model, voices)] if sharing == "shared" else [Worker(model, voices) for _ in names[:2]]
            for w in workers:
                w.say("こんにちは。", voice=names[0], instructions=STYLE, seed=0, **options)
            footprint = round(sum(w.footprint_gb() for w in workers), 2)
            for schedule in args.schedules:
                for offset in args.offsets:
                    for seed in args.seeds:
                        t0 = time.perf_counter() + 0.05
                        results = [None, None]

                        def one(i):
                            w = workers[0] if sharing == "shared" else workers[i]
                            start = t0 + offset * i
                            results[i] = summarize(speak_call(w, names[i], "long", schedule, seed, options, start),
                                                   w.sample_rate, start)

                        threads = [threading.Thread(target=one, args=(i,)) for i in range(2)]
                        for t in threads:
                            t.start()
                        for t in threads:
                            t.join()
                        row = {"config": config, "two": sharing, "schedule": schedule, "offset_s": offset,
                               "seed": seed, "footprint_gb": footprint, "calls": results}
                        rows.append(row)
                        print(json.dumps(row, ensure_ascii=False), flush=True)
            for w in workers:
                w.close()
    name = "two_calls.json" if args.two else "call.json"
    (HERE / "output" / name).write_text(json.dumps({"rows": rows}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
