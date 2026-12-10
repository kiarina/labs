#!/usr/bin/env python3
"""Spirits Garden's call speech on Irodori-TTS v5-Small: a transcript that arrives a few characters at a time,
cut into short spans, each span synthesized as one request, the spans played back to back as one utterance.

The inputs follow labs 2026/10/23/qwen3-tts-ggml-call-segments (copied, not imported): the same Japanese script,
the same arrival schedules (`ordinary`: one character every 130 ms; `recorded`: the cumulative character fractions
of a real call, `schedules.json`; `pause`: `ordinary` with the producer stopped for 2 s at two thirds; `full`: all
text at once), the same span rule as the app (voice_clone_tts `SpanRule`: punctuation from 8 characters on, else 24
characters), spans synthesized one at a time in order, the same seeds.

Irodori makes a span's audio all at once (no streaming), so a span's PCM arrives when its synthesis ends.

Variants:
- `plain`: the reference voice and the span text only (what the call sends: no tags)
- `style`: plus one Style caption for the whole call
- `cont`: `style`, and every span after the first continues the previous span (its audio and text as the preceding
  audio), so the model can carry the flow over the join

Usage (inside the upstream environment, see README):
    PYTHONPATH=vendor/Irodori-TTS uv run --project vendor/Irodori-TTS --no-sync python call.py \
        --ref-dir path/to/voice [--variants plain style cont] [--num-steps 40]
"""

from __future__ import annotations

import argparse
import json
import math
import platform
import queue
import re
import tempfile
import threading
import time
from pathlib import Path

import numpy as np
import soundfile as sf
import torch

from irodori_tts.inference_runtime import (
    InferenceRuntime,
    RuntimeKey,
    SamplingRequest,
    download_hf_checkpoint,
)

HERE = Path(__file__).resolve().parent
TEXTS = {
    # The script of the earlier call labs, and a longer reply of the length a call answer often has.
    "short": "うん、今日はいい天気ですね。少し散歩してから、駅前のカフェでコーヒーを飲みませんか？",
    "long": "そうだね、昨日の話の続きだけど、駅前のカフェは朝の八時から開いているよ。"
    "混む前に行くなら、少し早めに出たほうがいいかもしれないね。どうする？",
}
INTERVAL = 0.13
HOLDS = [0.0, 0.5, 1.0, 2.0]
STYLE = "親しい相手との自然な会話。落ち着いたテンポで、やわらかく話す。"


def boundary(text: str, closed: bool) -> int:
    """voice_clone_tts `spanEnd` for unspaced text with the default `SpanRule`."""
    for match in re.finditer(r"[、。！？!?.,;:]\s*", text):
        if match.end() >= 8:
            return match.end()
    if len(text) >= 24:
        return 24
    return len(text) if closed else 0


def produce(case: str, schedule: str, start: float, push, events: list) -> None:
    text = TEXTS[case]
    now = lambda: time.perf_counter() - start  # noqa: E731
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
        time.sleep(max(0.0, start + cadence["done_s"] - time.perf_counter()))
    else:
        for i, ch in enumerate(text):
            if schedule == "pause" and i == len(text) * 2 // 3:
                events.append({"type": "pause", "t": now(), "duration_s": 2.0})
                time.sleep(2.0)
            push(ch)
            time.sleep(INTERVAL)
    events.append({"type": "text.done", "t": now()})


def starvation(arrivals: list[tuple[float, int]], sr: int, hold: float) -> tuple[float, float]:
    """(playback start, cumulative starvation) when playback starts `hold` seconds after the first PCM."""
    start = arrivals[0][0] + hold
    play_end, gaps = start, 0.0
    for at, samples in arrivals:
        if at > play_end:
            if at - play_end >= 0.02:
                gaps += at - play_end
            play_end = at
        play_end += samples / sr
    return start, gaps


def run(runtime, refs, case, schedule, variant, seed, num_steps, out_dir: Path) -> dict:
    spans: queue.Queue = queue.Queue()
    events: list = []
    lock = threading.Lock()
    state = {"text": "", "cursor": 0, "closed": False}
    start = time.perf_counter()
    now = lambda: time.perf_counter() - start  # noqa: E731

    def cut():
        while True:
            n = boundary(state["text"][state["cursor"] :], state["closed"])
            if not n:
                return
            piece = state["text"][state["cursor"] : state["cursor"] + n]
            state["cursor"] += n
            events.append({"type": "span", "t": now(), "chars": n})
            spans.put(piece)

    def push(piece):
        with lock:
            state["text"] += piece
            cut()

    def producer():
        produce(case, schedule, start, push, events)
        with lock:
            state["closed"] = True
            cut()
        spans.put(None)

    threading.Thread(target=producer, daemon=True).start()

    results: list[dict] = []
    tmp = Path(tempfile.mkdtemp(prefix="irodori-call-"))
    sr = None
    while True:
        piece = spans.get()
        if piece is None:
            break
        record = {"text": piece, "request_t": now()}
        request = dict(text=piece, ref_wavs=refs, seed=seed, num_steps=num_steps)
        if variant in ("style", "cont"):
            request["style_caption"] = STYLE
        if variant == "cont" and results:
            prev = results[-1]
            prev_wav = tmp / f"{len(results) - 1}.wav"
            sf.write(prev_wav, prev["pcm"], sr)
            request["continuation_wav"] = str(prev_wav)
            request["original_text"] = prev["text"]
        result = runtime.synthesize(SamplingRequest(**request))
        if torch.backends.mps.is_available():
            torch.mps.synchronize()
        sr = result.sample_rate
        record["pcm"] = result.audio.squeeze(0).float().cpu().numpy()
        record["done_t"] = now()
        results.append(record)

    ordered, ready = [], 0.0
    for record in results:
        at = max(record["done_t"], ready)
        ordered.append((at, len(record["pcm"])))
        ready = at
    audio = np.concatenate([r["pcm"] for r in results])
    out = out_dir / f"{case}-{schedule}-s{seed}.wav"
    out.parent.mkdir(parents=True, exist_ok=True)
    sf.write(out, np.clip(audio, -1, 1), sr, subtype="PCM_16")
    text_done = next(e["t"] for e in events if e["type"] == "text.done")
    row = {
        "case": case, "schedule": schedule, "variant": variant, "num_steps": num_steps, "seed": seed,
        "wav": str(out.relative_to(HERE / "output")),
        "spans": [r["text"] for r in results],
        "span_audio_s": [round(len(r["pcm"]) / sr, 2) for r in results],
        "span_synth_s": [round(r["done_t"] - r["request_t"], 2) for r in results],
        "audio_seconds": round(len(audio) / sr, 3),
        "text_done_s": round(text_done, 3),
        "first_pcm_s": round(ordered[0][0], 3),
        "last_pcm_s": round(ordered[-1][0], 3),
    }
    for hold in HOLDS:
        begin, gaps = starvation(ordered, sr, hold)
        row[f"hold_{hold:g}"] = {"start_s": round(begin, 3), "starvation_s": round(gaps, 3)}
    return row


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--ref-dir", required=True, help="Folder of the reference voice's *.wav (not part of this lab).")
    p.add_argument("--ref-seconds", type=float, default=40.0)
    p.add_argument("--variants", nargs="*", default=["plain", "style", "cont"])
    p.add_argument("--cases", nargs="*", default=["short", "long"])
    p.add_argument("--schedules", nargs="*", default=["ordinary", "recorded", "pause"])
    p.add_argument("--seeds", type=int, nargs="*", default=[42, 43, 44])
    p.add_argument("--num-steps", type=int, default=40)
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
    # Warm-up (model, reference encoding, watermark), not counted: a call prepares the voice first.
    runtime.synthesize(SamplingRequest(text="こんにちは。", ref_wavs=refs, seed=0, num_steps=args.num_steps))
    runtime.synthesize(SamplingRequest(text="こんにちは。", ref_wavs=refs, seed=0, num_steps=args.num_steps, style_caption=STYLE))

    rows = []
    for variant in args.variants:
        out_dir = HERE / "output" / f"call-{variant}-steps{args.num_steps}"
        for seed in args.seeds:
            for case in args.cases:
                schedules = (["full"] if seed == args.seeds[0] else []) + args.schedules
                for schedule in schedules:
                    row = run(runtime, refs, case, schedule, variant, seed, args.num_steps, out_dir)
                    rows.append(row)
                    print(json.dumps({k: row[k] for k in ("variant", "case", "schedule", "seed", "first_pcm_s",
                                                          "span_synth_s", "hold_1", "hold_2")}, ensure_ascii=False), flush=True)
        (out_dir / "results.json").write_text(json.dumps(
            {"machine": platform.platform(), "torch": torch.__version__, "rows": [r for r in rows if r["variant"] == variant]},
            ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
