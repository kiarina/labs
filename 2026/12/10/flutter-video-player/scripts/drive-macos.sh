#!/usr/bin/env bash
# Run the macOS release build in AUTO mode, screenshot its window at each "SHOT" line.
# usage: scripts/drive-macos.sh <label>   (build first with BACKEND/AUTO defines)
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
label="$1"
out="$here/work/results/macos-$label"
mkdir -p "$out"
winid="$here/work/window-id"
[ -x "$winid" ] || swiftc -O -o "$winid" "$here/scripts/window-id.swift"
app="$here/app/build/macos/Build/Products/Release/video_player_lab.app/Contents/MacOS/video_player_lab"
"$app" > "$out/log.txt" 2>&1 &
pid=$!
seen=0
for _ in $(seq 1 400); do
  sleep 0.5
  if ! kill -0 $pid 2>/dev/null; then echo "app exited"; break; fi
  total=$(grep -c 'VPLAB SHOT ' "$out/log.txt")
  while [ "$seen" -lt "$total" ]; do
    seen=$((seen+1))
    name=$(grep 'VPLAB SHOT ' "$out/log.txt" | sed -n "${seen}p" | awk '{print $NF}')
    sleep 0.5
    wid=$("$winid" $pid)
    screencapture -x -o -l "$wid" "$out/$name.png"
  done
  grep -q 'VPLAB DONE' "$out/log.txt" && break
done
kill -9 $pid 2>/dev/null
grep VPLAB "$out/log.txt"
