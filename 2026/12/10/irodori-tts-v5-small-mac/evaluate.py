#!/usr/bin/env python3
"""Transcribe every output with Whisper and write a listening page.

Run after the benches (Whisper on the GPU would disturb their timings):

    uv run --with mlx-whisper==0.4.3 python evaluate.py

Writes output/transcripts.json and output/index.html (serve output/ to listen).
"""

from __future__ import annotations

import html
import json
import re
from pathlib import Path

import mlx_whisper
from huggingface_hub import snapshot_download

HERE = Path(__file__).resolve().parent
OUTPUT = HERE / "output"
WHISPER = ("mlx-community/whisper-large-v3-turbo", "a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb")


def main() -> None:
    model = snapshot_download(WHISPER[0], revision=WHISPER[1])
    transcripts: dict[str, str] = {}
    for wav in sorted(OUTPUT.glob("*/*.wav")):
        key = f"{wav.parent.name}/{wav.name}"
        result = mlx_whisper.transcribe(str(wav), path_or_hf_repo=model, language="ja")
        transcripts[key] = result["text"].strip()
        print(key, transcripts[key], flush=True)
    (OUTPUT / "transcripts.json").write_text(json.dumps(transcripts, ensure_ascii=False, indent=2))

    configs = sorted({k.split("/")[0] for k in transcripts})
    cases = sorted({k.split("/")[1] for k in transcripts})
    rows = []
    for case in cases:
        cells = []
        for config in configs:
            key = f"{config}/{case}"
            if key in transcripts:
                cells.append(
                    f'<td><audio controls preload="none" src="{html.escape(key)}"></audio>'
                    f"<div class=t>{html.escape(transcripts[key])}</div></td>"
                )
            else:
                cells.append("<td></td>")
        rows.append(f"<tr><th>{html.escape(re.sub(r'.wav$', '', case))}</th>{''.join(cells)}</tr>")
    page = f"""<!doctype html><meta charset=utf-8><title>Irodori-TTS v5-Small on Apple Silicon</title>
<style>body{{font-family:system-ui;margin:24px}}td,th{{border:1px solid #ccc;padding:8px;vertical-align:top}}
.t{{font-size:13px;color:#444;max-width:360px}}</style>
<h1>Irodori-TTS v5-Small</h1><p>seed 0。文字は Whisper large-v3-turbo の書き起こし（読みの確認の補助）。</p>
<table><tr><th></th>{''.join(f'<th>{c}</th>' for c in configs)}</tr>{''.join(rows)}</table>"""
    (OUTPUT / "index.html").write_text(page)


if __name__ == "__main__":
    main()
