#!/usr/bin/env bash
# Contact sheet of one run: rows = clips, columns = a (after play) / b (after seek) / c (full screen).
# usage: scripts/sheet.sh work/results/<run>
set -euo pipefail
d="$1"
files=()
for c in h264_aac.mp4 hevc_aac.mp4 iphone_hevc.mov vp9_opus.webm; do
  for p in a b b2 c; do
    f="$d/$c-$p.png"; [ -f "$f" ] && files+=("$f") || files+=("null:")
  done
done
montage "${files[@]}" -tile 4x4 -geometry 360x360+4+4 -background '#333' "$d-sheet.png"
echo "$d-sheet.png"
