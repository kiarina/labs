#!/usr/bin/env python3
"""Barge-in through `speech worker`, as the PyTorch lab measured it (2026/12/10/irodori-tts-v5-small-mac
`interrupt.py`): a long reply is spoken span by span (every span sent at once; the worker makes them in order), and
`--after` seconds into its playback the user talks over it. Every request of the reply still in flight is cancelled
(`cancel`: a waiting one ends at once, the running one at its next sampler step) and the next reply is sent at once.
Measured: from the barge-in to the next reply's first audio.

    uv run interrupt.py --voice owner=path/owner.voice.gguf
"""

from __future__ import annotations

import argparse
import json
import time

from call import CONFIGS, STYLE, boundary
from worker import HERE, Worker

LONG = "昔々、ある山のふもとに、小さな村がありました。村の人たちは毎朝、川で水をくみ、畑を耕して、静かに暮らしていました。"
NEXT = "はい、どうしましたか？"


def spans_of(text: str) -> list[str]:
    out, cursor = [], 0
    while cursor < len(text):
        n = boundary(text[cursor:], True)
        out.append(text[cursor: cursor + n])
        cursor += n
    return out


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--voice", required=True, help="NAME=FILE")
    p.add_argument("--configs", nargs="*", default=list(CONFIGS))
    p.add_argument("--after", type=float, nargs="*", default=[0.5, 1.0, 2.0])
    p.add_argument("--seeds", type=int, nargs="*", default=[42, 43, 44])
    args = p.parse_args()
    name, path = args.voice.split("=", 1)
    rows = []
    for config in args.configs:
        model, options = CONFIGS[config]
        worker = Worker(model, {name: path})
        worker.say(NEXT, voice=name, instructions=STYLE, seed=0, **options)  # warm-up
        for after in args.after:
            for seed in args.seeds:
                answers = [worker.synthesize(s, voice=name, instructions=STYLE, seed=seed, **options) for s in spans_of(LONG)]
                while answers[0].first is None:
                    time.sleep(0.002)
                barge = answers[0].first + after
                time.sleep(max(0.0, barge - time.perf_counter()))
                running = next((i for i, a in enumerate(answers) if not a.done.is_set()), None)
                for a in answers:
                    if not a.done.is_set():
                        worker.cancel(a)
                nxt = worker.synthesize(NEXT, voice=name, instructions=STYLE, seed=seed, **options)
                nxt.done.wait()
                for a in answers:
                    a.done.wait()
                row = {"config": config, "after_s": after, "seed": seed,
                       "span_in_progress": spans_of(LONG)[running] if running is not None else None,
                       "cancelled": sum(a.end["type"] == "cancelled" for a in answers),
                       "next_first_audio_after_barge_s": round(nxt.first - barge, 3)}
                rows.append(row)
                print(json.dumps(row, ensure_ascii=False), flush=True)
        worker.close()
    (HERE / "output" / "interrupt.json").write_text(json.dumps({"rows": rows}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
