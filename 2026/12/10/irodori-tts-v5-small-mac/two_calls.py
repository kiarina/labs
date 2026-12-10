#!/usr/bin/env python3
"""Two calls at once on one Irodori-TTS v5-Small: both transcripts arrive a few characters at a time, each is cut into
spans by the app's rule, and one model makes the spans of both.

The inputs are those of `call.py` (the `style` variant: one Style caption, no tags). The two calls have different
reference voices and start together or `--offsets` apart. Two ways to share the model:
- `serial`: one span at a time; the calls take turns as their spans become ready (the runtime's lock)
- `batch`: whenever the model is free, the next waiting span of every call is made together in one `synthesize_batch`
  (the requests may differ in text and reference; they share the step count and guidance). When one call has a span
  ready, the others get up to `--gather` seconds to have theirs ready too

For every call: the first PCM from its own first character, and the starvation when playback starts without holding /
1 s after the first PCM (as in `call.py`).

Usage (inside the upstream environment, see README):
    PYTHONPATH=vendor/Irodori-TTS:. uv run --project vendor/Irodori-TTS --no-sync python two_calls.py \
        --ref-dir A=DIR --ref-dir B=DIR
"""

from __future__ import annotations

import argparse
import collections
import json
import platform
import threading
import time
from pathlib import Path

import soundfile as sf
import torch

from call import HOLDS, STYLE, boundary, produce, starvation
from irodori_tts.inference_runtime import (
    InferenceRuntime,
    RuntimeKey,
    SamplingRequest,
    download_hf_checkpoint,
)

HERE = Path(__file__).resolve().parent
# PyTorch's MPS backend is not safe to drive from two threads at once (Metal asserts "commit an already committed
# command buffer"), so every GPU call, synchronize included, holds this lock.
GPU = threading.Lock()


def refs_of(directory: str, max_seconds: float) -> list[str]:
    out, total = [], 0.0
    for wav in sorted(Path(directory).glob("*.wav")):
        seconds = sf.info(str(wav)).duration
        if total + seconds > max_seconds and out:
            break
        out.append(str(wav))
        total += seconds
    return out


def sync() -> None:
    if torch.backends.mps.is_available():
        torch.mps.synchronize()


class Call:
    def __init__(self, name, refs, case, schedule, offset, t0):
        self.name, self.refs, self.case, self.schedule = name, refs, case, schedule
        self.start = t0 + offset
        self.text, self.cursor, self.closed = "", 0, False
        self.ready: collections.deque[str] = collections.deque()
        self.done_spans: list[tuple[float, int, int]] = []  # (made at, samples, sample rate)
        self.finished = False

    def run_producer(self, cond: threading.Condition):
        time.sleep(max(0.0, self.start - time.perf_counter()))

        def push(piece):
            with cond:
                self.text += piece
                self._cut()
                cond.notify_all()

        produce(self.case, self.schedule, self.start, push, [])
        with cond:
            self.closed = True
            self._cut()
            cond.notify_all()

    def _cut(self):
        while True:
            n = boundary(self.text[self.cursor :], self.closed)
            if not n:
                return
            self.ready.append(self.text[self.cursor : self.cursor + n])
            self.cursor += n

    @property
    def drained(self) -> bool:
        return self.closed and not self.ready and self.cursor >= len(self.text)

    def row(self) -> dict:
        sr = self.done_spans[0][2]
        ordered, ready = [], 0.0
        for at, samples, _ in self.done_spans:
            at = max(at - self.start, ready)
            ordered.append((at, samples))
            ready = at
        row = {"call": self.name, "case": self.case, "first_pcm_s": round(ordered[0][0], 3),
               "spans": len(ordered), "audio_s": round(sum(s for _, s in ordered) / sr, 2)}
        for hold in HOLDS:
            begin, gaps = starvation(ordered, sr, hold)
            row[f"hold_{hold:g}"] = {"start_s": round(begin, 3), "starvation_s": round(gaps, 3)}
        return row


def request(call: Call, piece: str, seed: int, steps: int) -> SamplingRequest:
    return SamplingRequest(text=piece, ref_wavs=call.refs, seed=seed, num_steps=steps, style_caption=STYLE)


def run(runtime, voices, cases, schedule, offset, mode, seed, steps, gather) -> dict:
    cond = threading.Condition()
    t0 = time.perf_counter() + 0.05
    calls = [Call(name, refs, case, schedule, offset * i, t0) for i, ((name, refs), case) in enumerate(zip(voices, cases))]
    producers = [threading.Thread(target=c.run_producer, args=(cond,)) for c in calls]
    for t in producers:
        t.start()
    batch_sizes = []

    if mode == "serial":
        def worker(call: Call):
            while True:
                with cond:
                    cond.wait_for(lambda: call.ready or call.drained)
                    if not call.ready:
                        return
                    piece = call.ready.popleft()
                with GPU:
                    result = runtime.synthesize(request(call, piece, seed, steps))
                    sync()
                call.done_spans.append((time.perf_counter(), result.audio.shape[-1], result.sample_rate))

        workers = [threading.Thread(target=worker, args=(c,)) for c in calls]
        for t in workers:
            t.start()
        for t in workers:
            t.join()
    else:
        while True:
            with cond:
                cond.wait_for(lambda: any(c.ready for c in calls) or all(c.drained for c in calls))
                # Give the other calls up to `gather` seconds to have a span ready too, so they share the batch.
                cond.wait_for(lambda: all(c.ready or c.drained for c in calls), timeout=gather)
                batch = [(c, c.ready.popleft()) for c in calls if c.ready]
            if not batch:
                break
            batch_sizes.append(len(batch))
            with GPU:
                results = runtime.synthesize_batch([request(c, piece, seed, steps) for c, piece in batch])
                sync()
            now = time.perf_counter()
            for (c, _), result in zip(batch, results):
                c.done_spans.append((now, result.audio.shape[-1], result.sample_rate))
    for t in producers:
        t.join()
    return {"mode": mode, "gather_s": gather if mode == "batch" else None, "num_steps": steps, "schedule": schedule, "offset_s": offset, "seed": seed,
            "batch_sizes": batch_sizes, "calls": [c.row() for c in calls]}


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--ref-dir", action="append", required=True, help="NAME=DIR, twice (one voice per call).")
    p.add_argument("--ref-seconds", type=float, default=40.0)
    p.add_argument("--modes", nargs="*", default=["serial", "batch"])
    p.add_argument("--steps", type=int, nargs="*", default=[20, 40])
    p.add_argument("--schedules", nargs="*", default=["ordinary", "recorded"])
    p.add_argument("--offsets", type=float, nargs="*", default=[0.0, 1.0])
    p.add_argument("--seeds", type=int, nargs="*", default=[42, 43])
    p.add_argument("--gather", type=float, default=0.2, help="batch: how long to wait for the other calls' spans.")
    p.add_argument("--device", default="mps")
    args = p.parse_args()

    voices = []
    for spec in args.ref_dir:
        name, directory = spec.split("=", 1)
        voices.append((name, refs_of(directory, args.ref_seconds)))
    runtime = InferenceRuntime.from_key(
        RuntimeKey(checkpoint=download_hf_checkpoint("Aratako/Irodori-TTS-v5-Small"),
                   model_device=args.device, codec_device=args.device)
    )
    for steps in args.steps:  # warm-up (both voices, single and batched), not counted
        warm = [SamplingRequest(text="こんにちは。", ref_wavs=refs, seed=0, num_steps=steps, style_caption=STYLE)
                for _, refs in voices]
        for r in warm:
            runtime.synthesize(r)
        runtime.synthesize_batch(warm)

    rows = []
    for steps in args.steps:
        for mode in args.modes:
            for schedule in args.schedules:
                for offset in args.offsets:
                    for seed in args.seeds:
                        row = run(runtime, voices, ["long", "long"], schedule, offset, mode, seed, steps, args.gather)
                        rows.append(row)
                        print(json.dumps(row, ensure_ascii=False), flush=True)
    (HERE / "output" / "two_calls.json").write_text(json.dumps(
        {"machine": platform.platform(), "torch": torch.__version__, "rows": rows}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
