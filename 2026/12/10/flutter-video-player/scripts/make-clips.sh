#!/usr/bin/env bash
# Generate the four test clips into app/assets/clips/ (git-ignored).
set -euo pipefail
cd "$(dirname "$0")/../app"
out=assets/clips
mkdir -p "$out"
v=(-f lavfi -i "testsrc2=size=1280x720:rate=30" -f lavfi -i "sine=frequency=440:sample_rate=48000")
common=(-t 12 -pix_fmt yuv420p -y -hide_banner -loglevel error)
# 1. mp4 H.264 + AAC
ffmpeg "${v[@]}" -c:v libx264 -profile:v high -preset veryfast -crf 28 -g 30 -c:a aac -b:a 96k -movflags +faststart "${common[@]}" "$out/h264_aac.mp4"
# 2. mp4 HEVC (hvc1 tag so Apple players accept it) + AAC
ffmpeg "${v[@]}" -c:v libx265 -preset veryfast -crf 30 -x265-params keyint=30:log-level=error -tag:v hvc1 -c:a aac -b:a 96k -movflags +faststart "${common[@]}" "$out/hevc_aac.mp4"
# 3. mov like an iPhone recording: HEVC (hvc1) 1920x1080 stored landscape with a 90-degree
#    display matrix (portrait), AAC, QuickTime container
ffmpeg -f lavfi -i "testsrc2=size=1920x1080:rate=30" -f lavfi -i "sine=frequency=660:sample_rate=48000" \
  -c:v libx265 -preset veryfast -crf 30 -x265-params keyint=30:log-level=error -tag:v hvc1 \
  -c:a aac -b:a 96k -f mov "${common[@]}" "$out/.landscape.mov"
# display_rotation is an input option: remux with a 90-degree display matrix
ffmpeg -hide_banner -loglevel error -y -display_rotation:v:0 90 -i "$out/.landscape.mov" -map 0 -c copy -tag:v hvc1 -f mov "$out/iphone_hevc.mov"
rm -f "$out/.landscape.mov"
# 4. webm VP9 + Opus
ffmpeg "${v[@]}" -c:v libvpx-vp9 -b:v 0 -crf 40 -deadline realtime -cpu-used 8 -g 30 -c:a libopus -b:a 96k "${common[@]}" "$out/vp9_opus.webm"
ls -l "$out"
