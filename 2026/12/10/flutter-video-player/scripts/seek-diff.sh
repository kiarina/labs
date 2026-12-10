#!/usr/bin/env bash
# Changed pixels (fuzz 5%) between the paused frame before seek (a), 1.5 s after the seek (b)
# and 4.5 s after the seek (b2, if present). A frame that did not follow the seek shows
# only the progress bar / time label changing (a few thousand pixels at most).
# usage: scripts/seek-diff.sh work/results/<run>...
for d in "$@"; do
  for c in h264_aac.mp4 hevc_aac.mp4 iphone_hevc.mov vp9_opus.webm; do
    [ -f "$d/$c-a.png" ] || { echo "$(basename "$d") $c (no shots)"; continue; }
    ab=$(magick compare -metric AE -fuzz 5% "$d/$c-a.png" "$d/$c-b.png" null: 2>&1 | cut -d' ' -f1)
    ab2=-; [ -f "$d/$c-b2.png" ] && ab2=$(magick compare -metric AE -fuzz 5% "$d/$c-a.png" "$d/$c-b2.png" null: 2>&1 | cut -d' ' -f1)
    px=$(magick identify -format '%[fx:w*h]' "$d/$c-a.png")
    echo "$(basename "$d") $c a-b=$ab a-b2=$ab2 of=$px"
  done
done
