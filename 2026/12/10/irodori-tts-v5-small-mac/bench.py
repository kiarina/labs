#!/usr/bin/env python3
"""Measure Irodori-TTS v5-Small on Apple Silicon (MPS / CPU) and write the audio for listening.

Run inside the environment of the pinned upstream checkout (see README):

    uv run --project vendor/Irodori-TTS --no-sync python bench.py --device mps --precision fp32

Reference voices for the cloning cases are given with --ref-dir NAME=DIR (all *.wav in DIR,
sorted, up to --ref-seconds). They are not part of this lab.
"""

from __future__ import annotations

import argparse
import json
import platform
import subprocess
import time
from pathlib import Path

import torch

from irodori_tts.inference_runtime import (
    InferenceRuntime,
    RuntimeKey,
    SamplingRequest,
    download_hf_checkpoint,
    save_wav,
)

HERE = Path(__file__).resolve().parent

# Short-form news narration (the use case that motivated this lab) and a few tag checks.
NEWS = (
    "[calm, measured narration]今から一年前の今日、ある町で小さな商店街の再開発が始まりました。"
    "当時は反対の声も多く、[pause]計画は何度も見直されました。"
    "[curious]では、その商店街は今、どうなっているのでしょうか。"
)
CASES = {
    "design-news-male": dict(
        text=NEWS,
        voice_caption="落ち着いた低めの声の、三十代の男性。はっきりとした発音。",
        style_caption="ニュース番組のナレーション。落ち着いて、一定のペースで明瞭に語る。",
    ),
    "design-news-female": dict(
        text=NEWS,
        voice_caption="明るく澄んだ声の、二十代の女性。",
        style_caption="親しみやすいナレーション。やや速めのテンポで、はきはきと話す。",
    ),
    "design-tags": dict(
        text="[hesitant, shy]あの……[soft inhale]これ、受け取ってもらえますか。"
        "[soft breathy giggle]もう、そんなこと言って。<whisper>ここだけの話だよ。</whisper>",
        voice_caption="柔らかく可愛らしい声の若い女性。",
    ),
    "design-plain-short": dict(
        text="おはようございます。今日も一日、よろしくお願いします。",
        voice_caption="落ち着いた声の大人の女性。",
    ),
}
CLONE_TEXTS = {
    "greeting": "[cheerful, animated]こんにちはにゃ、みぃねこだにゃん！今日は下呂温泉を紹介するにゃ。",
    "news": "[calm, measured narration]一年前の今日、名古屋駅の前で新しいビルの工事が始まったにゃ。"
    "[curious]今はどうなっているのか、見に行ってみたにゃん。",
}


def collect_refs(directory: Path, max_seconds: float) -> list[str]:
    import soundfile as sf

    out, total = [], 0.0
    for wav in sorted(directory.glob("*.wav")):
        seconds = sf.info(str(wav)).duration
        if total + seconds > max_seconds and out:
            break
        out.append(str(wav))
        total += seconds
    return out


def sync(device: str) -> None:
    if device == "mps":
        torch.mps.synchronize()


def mps_mem_gib() -> float | None:
    if torch.backends.mps.is_available():
        return round(torch.mps.driver_allocated_memory() / 2**30, 2)
    return None


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--device", default="mps")
    p.add_argument("--codec-device", default=None, help="Default: same as --device.")
    p.add_argument("--precision", default="fp32", choices=["fp32", "bf16"])
    p.add_argument("--checkpoint", default="Aratako/Irodori-TTS-v5-Small")
    p.add_argument("--cases", nargs="*", default=None, help="Default: all design cases.")
    p.add_argument("--ref-dir", action="append", default=[], help="NAME=DIR for cloning cases.")
    p.add_argument("--ref-seconds", type=float, default=40.0)
    p.add_argument("--num-steps", type=int, default=None)
    p.add_argument("--seed", type=int, default=0)
    p.add_argument("--repeat", type=int, default=1, help="Runs per case; the first is warm-up when >1.")
    p.add_argument("--tag", default=None, help="Output subfolder. Default: device-precision.")
    args = p.parse_args()

    codec_device = args.codec_device or args.device
    tag = args.tag or f"{args.device}-{args.precision}"
    out_dir = HERE / "output" / tag
    out_dir.mkdir(parents=True, exist_ok=True)

    requests: dict[str, dict] = {}
    for name, req in CASES.items():
        if args.cases is None or name in args.cases:
            requests[name] = req
    for spec in args.ref_dir:
        ref_name, ref_dir = spec.split("=", 1)
        refs = collect_refs(Path(ref_dir), args.ref_seconds)
        for text_name, text in CLONE_TEXTS.items():
            name = f"clone-{ref_name}-{text_name}"
            if args.cases is None or name in args.cases or f"clone-{ref_name}" in args.cases:
                requests[name] = dict(text=text, ref_wavs=refs)

    t0 = time.perf_counter()
    checkpoint = download_hf_checkpoint(args.checkpoint)
    t_download = time.perf_counter() - t0
    t0 = time.perf_counter()
    runtime = InferenceRuntime.from_key(
        RuntimeKey(
            checkpoint=checkpoint,
            model_device=args.device,
            model_precision=args.precision,
            codec_device=codec_device,
        )
    )
    sync(args.device)
    t_load = time.perf_counter() - t0
    print(f"download/resolve {t_download:.1f}s, load {t_load:.1f}s, mem {mps_mem_gib()} GiB", flush=True)

    rows = []
    for name, req in requests.items():
        for run in range(args.repeat):
            request = SamplingRequest(**req, seed=args.seed, num_steps=args.num_steps)
            sync(args.device)
            t0 = time.perf_counter()
            result = runtime.synthesize(request)
            sync(args.device)
            wall = time.perf_counter() - t0
            audio_seconds = result.audio.shape[-1] / result.sample_rate
            row = dict(
                case=name,
                run=run,
                audio_seconds=round(audio_seconds, 2),
                wall_seconds=round(wall, 2),
                rtf=round(wall / audio_seconds, 3),
                stages={k: round(v, 3) for k, v in result.stage_timings},
                mem_gib=mps_mem_gib(),
                messages=list(result.messages),
            )
            rows.append(row)
            print(json.dumps(row, ensure_ascii=False), flush=True)
            if run == args.repeat - 1:
                save_wav(str(out_dir / f"{name}.wav"), result.audio, result.sample_rate)

    chip = subprocess.run(
        ["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True
    ).stdout.strip()
    summary = dict(
        checkpoint=args.checkpoint,
        device=args.device,
        codec_device=codec_device,
        precision=args.precision,
        num_steps=args.num_steps,
        seed=args.seed,
        torch=torch.__version__,
        machine=f"{chip} / {platform.platform()}",
        load_seconds=round(t_load, 1),
        rows=rows,
    )
    (out_dir / "results.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
