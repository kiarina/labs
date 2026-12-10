#!/usr/bin/env python3
"""Speed, memory and audio of Irodori-TTS v5 on speech.cpp (Metal), through `speech worker`, with the cases of the
PyTorch lab (2026/12/10/irodori-tts-v5-small-mac `bench.py`, copied): voice design, tags and cloning.

    uv run bench.py --voice owner=path/owner.voice.gguf --voice miineko=path/miineko.voice.gguf

Voices are made with `speech voice irodori-tts-v5 take-1.wav ... NAME.voice.gguf` and are not part of this lab.
`irodori-tts-v5-mf` takes no voice caption, so it runs the cloning cases alone.
"""

from __future__ import annotations

import argparse
import json
import platform
import subprocess

import soundfile as sf

from worker import HERE, Worker

NEWS = (
    "[calm, measured narration]今から一年前の今日、ある町で小さな商店街の再開発が始まりました。"
    "当時は反対の声も多く、[pause]計画は何度も見直されました。"
    "[curious]では、その商店街は今、どうなっているのでしょうか。"
)
DESIGN = {
    "design-news-male": dict(text=NEWS, voice_caption="落ち着いた低めの声の、三十代の男性。はっきりとした発音。",
                             instructions="ニュース番組のナレーション。落ち着いて、一定のペースで明瞭に語る。"),
    "design-news-female": dict(text=NEWS, voice_caption="明るく澄んだ声の、二十代の女性。",
                               instructions="親しみやすいナレーション。やや速めのテンポで、はきはきと話す。"),
    "design-tags": dict(text="[hesitant, shy]あの……[soft inhale]これ、受け取ってもらえますか。"
                             "[soft breathy giggle]もう、そんなこと言って。<whisper>ここだけの話だよ。</whisper>",
                        voice_caption="柔らかく可愛らしい声の若い女性。"),
    "design-plain-short": dict(text="おはようございます。今日も一日、よろしくお願いします。", voice_caption="落ち着いた声の大人の女性。"),
}
CLONE_TEXTS = {
    "greeting": "[cheerful, animated]こんにちはにゃ、みぃねこだにゃん！今日は下呂温泉を紹介するにゃ。",
    "news": "[calm, measured narration]一年前の今日、名古屋駅の前で新しいビルの工事が始まったにゃ。"
            "[curious]今はどうなっているのか、見に行ってみたにゃん。",
}
CONFIGS = {
    "v5-steps40": ("irodori-tts-v5", {}),
    "v5-steps20": ("irodori-tts-v5", {"steps": 20}),
    "v5-mf": ("irodori-tts-v5-mf", {}),
}


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--voice", action="append", default=[], help="NAME=FILE (voice file or WAVE).")
    p.add_argument("--configs", nargs="*", default=list(CONFIGS))
    p.add_argument("--seed", type=int, default=0)
    p.add_argument("--repeat", type=int, default=2)
    p.add_argument("--label", default="", help="Prefix of the output folders (output/<label>-<config>).")
    args = p.parse_args()
    voices = dict(v.split("=", 1) for v in args.voice)
    if platform.system() == "Darwin":
        chip = subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True).stdout.strip()
    else:
        chip = subprocess.run(["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"], capture_output=True, text=True).stdout.strip()

    for config in args.configs:
        model, extra = CONFIGS[config]
        worker = Worker(model, voices)
        out_dir = HERE / "output" / (f"{args.label}-{config}" if args.label else config)
        out_dir.mkdir(parents=True, exist_ok=True)
        cases = {} if model.endswith("-mf") else {k: dict(v, voice="none") for k, v in DESIGN.items()}
        for name in voices:
            for text_name, text in CLONE_TEXTS.items():
                cases[f"clone-{name}-{text_name}"] = dict(text=text, voice=name)
        rows, peak = [], 0.0
        for case, req in cases.items():
            for run in range(args.repeat):
                answer = worker.say(**req, **extra, seed=args.seed)
                audio = answer.audio
                seconds = len(audio) / worker.sample_rate
                total = answer.chunks[-1][0] - answer.sent
                peak = max(peak, worker.footprint_gb())
                row = dict(case=case, run=run, audio_seconds=round(seconds, 2),
                           first_audio_s=round(answer.first - answer.sent, 3), total_s=round(total, 3),
                           rtf=round(total / seconds, 3))
                rows.append(row)
                print(config, json.dumps(row, ensure_ascii=False), flush=True)
                if run == args.repeat - 1:
                    sf.write(out_dir / f"{case}.wav", audio, worker.sample_rate, subtype="PCM_16")
        summary = dict(model=model, options=extra, seed=args.seed, machine=f"{chip} / {platform.platform()}",
                       speech=worker.info.get("version"), load_seconds=round(worker.load_seconds, 2),
                       peak_footprint_gb=round(peak, 2), rows=rows)
        (out_dir / "results.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2))
        print(config, "load", summary["load_seconds"], "s, peak footprint", summary["peak_footprint_gb"], "GB", flush=True)
        worker.close()


if __name__ == "__main__":
    main()
