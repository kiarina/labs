#!/usr/bin/env python3
"""Whisper large-v3-turbo transcribes every reply of `conversation.py`; the character error rate against the reply's
text, without punctuation and spaces. A help to find misreadings, not a measure of quality (Whisper writes the same
word in other characters at times, and mishears).

    uv run --no-project --with mlx-whisper==0.4.3 python score_conversation.py output/conversation-tyc02
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

import mlx_whisper
from huggingface_hub import snapshot_download

WHISPER = ("mlx-community/whisper-large-v3-turbo", "a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb")


def norm(s: str) -> str:
    return re.sub(r"[\s、。，．,.!?！？…「」『』（）()]", "", s)


def distance(a: str, b: str) -> int:
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def main() -> None:
    out = Path(sys.argv[1])
    data = json.loads((out / "results.json").read_text())
    model = snapshot_download(WHISPER[0], revision=WHISPER[1])
    for row in data["rows"]:
        wav = out / f"{row['config']}-s{row['seed']}-r{row['reply']}.wav"
        heard = mlx_whisper.transcribe(str(wav), path_or_hf_repo=model, language="ja")["text"].strip()
        ref = norm(data["replies"][row["reply"]])
        row["transcript"] = heard
        row["cer"] = round(distance(ref, norm(heard)) / len(ref), 3)
        print(row["config"], row["seed"], row["reply"], row["cer"], heard, flush=True)
    (out / "results.json").write_text(json.dumps(data, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
