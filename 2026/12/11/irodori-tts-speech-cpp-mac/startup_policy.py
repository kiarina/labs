#!/usr/bin/env python3
"""Plays the conversations again (the audio as it came, from conversation.py's results) under ways of starting a
reply's voice, as Spirits Garden's call does it (`CallSpeech`: hold the first audio until `buffer` seconds of it are
in, or until `wait` seconds after it came, or until the audio ends; then play everything back to back):

- `wait-if-short B/W`: the app's rule for Irodori: play at once when the first audio is B seconds or more; else
  wait for more audio until B seconds are in, at most W seconds after the first audio
- `hold H`: always hold H seconds after the first audio (the fixed pre-roll measured before)

For each: when the voice starts (from the reply's first character), and the gaps while it plays.

    uv run startup_policy.py output/conversation-tyc02/results.json [more results.json ...]
"""

from __future__ import annotations

import argparse
import json
import statistics
from pathlib import Path

WAIT_IF_SHORT = [(b, w) for b in (1.0, 1.5, 2.0, 2.5, 3.0) for w in (0.5, 0.75, 1.0, 1.5)]
HOLDS = [0.0, 0.5, 0.75, 1.0]


def release(arrivals, rate, buffer, wait):
    """When CallSpeech starts playing: (seconds from the first character)."""
    t0, held = arrivals[0][0], 0.0
    for at, samples in arrivals:
        if at > t0 + wait:
            return t0 + wait
        held += samples / rate
        if held >= buffer:
            return at
    return arrivals[-1][0]  # the audio ended


def gaps(arrivals, rate, play):
    t, total, worst = play, 0.0, 0.0
    for at, samples in arrivals:
        if at > t:
            if at - t >= 0.02:
                total += at - t
                worst = max(worst, at - t)
            t = at
        t += samples / rate
    return total, worst


def summary(rows, play_of):
    starts, broken, worst = [], 0, 0.0
    for r in rows:
        play = play_of(r)
        g, w = gaps(r["arrivals"], r["rate"], play)
        starts.append(play)
        broken += g > 0
        worst = max(worst, w)
    return {
        "start_median_s": round(statistics.median(starts), 2),
        "start_mean_s": round(statistics.mean(starts), 2),
        "start_max_s": round(max(starts), 2),
        "replies_with_gaps": f"{broken}/{len(rows)}",
        "worst_gap_s": round(worst, 2),
    }


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("results", nargs="+", type=Path)
    p.add_argument("--configs", nargs="*", help="Only these configs (default: every Irodori config).")
    args = p.parse_args()
    out = {}
    for path in args.results:
        rows = [r for r in json.loads(path.read_text())["rows"] if "arrivals" in r]
        for config in sorted({r["config"] for r in rows}):
            if args.configs and config not in args.configs:
                continue
            these = [r for r in rows if r["config"] == config]
            table = {}
            for b, w in WAIT_IF_SHORT:
                table[f"wait-if-short {b}/{w}"] = summary(these, lambda r: release(r["arrivals"], r["rate"], b, w))
            for h in HOLDS:
                table[f"hold {h}"] = summary(these, lambda r: r["arrivals"][0][0] + h)
            out[f"{path.parent.name}/{config}"] = table
            print(f"## {path.parent.name} / {config} ({len(these)} replies)")
            for name, s in table.items():
                print(f"  {name:24} {json.dumps(s)}")
    (args.results[0].parent / "startup_policy.json").write_text(json.dumps(out, indent=2))


if __name__ == "__main__":
    main()
