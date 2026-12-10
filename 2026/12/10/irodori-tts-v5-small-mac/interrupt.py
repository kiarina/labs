#!/usr/bin/env python3
"""Barge-in on Irodori-TTS v5-Small: the user talks over a reply, the reply stops, the next reply starts at once.

As in labs 2026/10/23/qwen3-tts-ggml-call-segments (`interrupt.py`, copied in spirit, not imported): a long reply is
spoken span by span (the app's span rule, spans made one at a time, playback from the first span without holding);
after `--after` seconds of playback the user barges in, and the next reply ("はい、どうしましたか？") is requested at once.
Measured: from the barge-in to the next reply's first audio.

Irodori makes a span in one go, so what decides the wait is the span being made at the barge-in:
- `wait`: it cannot be stopped; the next reply starts after it has finished (and is thrown away)
- `cancel`: `step_callback` raises at the next sampling step, so the span is abandoned between two steps
- `cancel-sync`: `cancel`, and the callback also waits for the GPU at every step (MPS queues work ahead of Python, and
  the queued steps still run after a cancel)

Usage (inside the upstream environment, see README):
    PYTHONPATH=vendor/Irodori-TTS uv run --project vendor/Irodori-TTS --no-sync python interrupt.py --ref-dir DIR
"""

from __future__ import annotations

import argparse
import json
import platform
import threading
import time
from pathlib import Path

import soundfile as sf
import torch

from call import STYLE, boundary
from irodori_tts.inference_runtime import (
    InferenceRuntime,
    RuntimeKey,
    SamplingRequest,
    download_hf_checkpoint,
)

HERE = Path(__file__).resolve().parent
LONG = "昔々、ある山のふもとに、小さな村がありました。村の人たちは毎朝、川で水をくみ、畑を耕して、静かに暮らしていました。"
NEXT = "はい、どうしましたか？"


# PyTorch's MPS backend is not safe to drive from two threads at once (Metal asserts "commit an already committed
# command buffer"), so every GPU call, synchronize included, holds this lock.
GPU = threading.Lock()


class Cancelled(Exception):
    pass


def spans_of(text: str) -> list[str]:
    out, cursor = [], 0
    while cursor < len(text):
        n = boundary(text[cursor:], True)
        out.append(text[cursor : cursor + n])
        cursor += n
    return out


def sync() -> None:
    if torch.backends.mps.is_available():
        torch.mps.synchronize()


def trial(runtime, refs, steps: int, mode: str, after: float, seed: int) -> dict:
    stop = threading.Event()
    state = {"playback_start": None, "audio_s": 0.0, "making": None, "made": []}
    t0 = time.perf_counter()

    def callback(done, total):
        if mode == "cancel-sync":
            sync()  # keep the GPU from running ahead of the steps, so a cancel takes effect at once
        if stop.is_set() and mode in ("cancel", "cancel-sync"):
            raise Cancelled

    def speaker():
        for piece in spans_of(LONG):
            if stop.is_set():
                return
            state["making"] = piece
            try:
                with GPU:
                    result = runtime.synthesize(
                        SamplingRequest(text=piece, ref_wavs=refs, seed=seed, num_steps=steps, style_caption=STYLE),
                        step_callback=callback,
                    )
                    sync()
            except Cancelled:
                state["cancelled_at"] = time.perf_counter()
                return
            now = time.perf_counter()
            state["made"].append(now - t0)
            if state["playback_start"] is None:
                state["playback_start"] = now
            state["audio_s"] += result.audio.shape[-1] / result.sample_rate
        state["making"] = None

    worker = threading.Thread(target=speaker)
    worker.start()
    while state["playback_start"] is None:
        time.sleep(0.005)
    # The user talks over the reply `after` seconds into its playback (playback stops there).
    barge = state["playback_start"] + after
    time.sleep(max(0.0, barge - time.perf_counter()))
    making = state["making"]
    stop.set()
    # The next reply is asked for at once; it waits for the runtime while the old span is still being made.
    with GPU:
        result = runtime.synthesize(
            SamplingRequest(text=NEXT, ref_wavs=refs, seed=seed, num_steps=steps, style_caption=STYLE)
        )
        sync()
    first = time.perf_counter()
    worker.join()
    return {
        "mode": mode, "num_steps": steps, "after_s": after, "seed": seed,
        "making_at_barge": making,
        "old_span_stopped_after_barge_s": round(state["cancelled_at"] - barge, 3) if "cancelled_at" in state else None,
        "next_first_audio_after_barge_s": round(first - barge, 3),
        "next_audio_s": round(result.audio.shape[-1] / result.sample_rate, 2),
        "old_spans_made_s": [round(t, 3) for t in state["made"]],
    }


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--ref-dir", required=True)
    p.add_argument("--ref-seconds", type=float, default=40.0)
    p.add_argument("--steps", type=int, nargs="*", default=[20, 40])
    p.add_argument("--modes", nargs="*", default=["wait", "cancel", "cancel-sync"])
    p.add_argument("--after", type=float, nargs="*", default=[0.5, 1.0, 2.0])
    p.add_argument("--seeds", type=int, nargs="*", default=[42, 43, 44])
    p.add_argument("--device", default="mps")
    args = p.parse_args()

    refs, total = [], 0.0
    for wav in sorted(Path(args.ref_dir).glob("*.wav")):
        seconds = sf.info(str(wav)).duration
        if total + seconds > args.ref_seconds and refs:
            break
        refs.append(str(wav))
        total += seconds
    runtime = InferenceRuntime.from_key(
        RuntimeKey(checkpoint=download_hf_checkpoint("Aratako/Irodori-TTS-v5-Small"),
                   model_device=args.device, codec_device=args.device)
    )
    for steps in args.steps:  # warm-up, not counted
        runtime.synthesize(SamplingRequest(text=NEXT, ref_wavs=refs, seed=0, num_steps=steps, style_caption=STYLE))

    rows = []
    for steps in args.steps:
        for mode in args.modes:
            for after in args.after:
                for seed in args.seeds:
                    row = trial(runtime, refs, steps, mode, after, seed)
                    rows.append(row)
                    print(json.dumps(row, ensure_ascii=False), flush=True)
    out = HERE / "output" / "interrupt.json"
    out.write_text(json.dumps({"machine": platform.platform(), "torch": torch.__version__, "spans": spans_of(LONG),
                               "rows": rows}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
