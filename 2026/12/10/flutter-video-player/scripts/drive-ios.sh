#!/usr/bin/env bash
# Install the iOS release build on a device, run AUTO mode with the console attached,
# screenshot at each "SHOT" line.  usage: scripts/drive-ios.sh <udid> <label>
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
udid="$1"; label="$2"
bid=dev.kiarina.labs.videoPlayerLab
out="$here/work/results/ios-$label"
mkdir -p "$out"
xcrun devicectl device install app --device "$udid" "$here/app/build/ios/iphoneos/Runner.app" >/dev/null || exit 1
xcrun devicectl device process launch --device "$udid" --terminate-existing --console "$bid" > "$out/log.txt" 2>&1 &
lpid=$!
seen=0
for _ in $(seq 1 300); do
  sleep 0.5
  total=$(grep -c 'VPLAB SHOT ' "$out/log.txt")
  while [ "$seen" -lt "$total" ]; do
    seen=$((seen+1))
    name=$(grep 'VPLAB SHOT ' "$out/log.txt" | sed -n "${seen}p" | awk '{print $NF}' | tr -d '\r')
    xcrun devicectl device capture screenshot --device "$udid" --destination "$out/$name.png" >/dev/null 2>&1
  done
  grep -q 'VPLAB DONE' "$out/log.txt" && break
done
kill $lpid 2>/dev/null
grep VPLAB "$out/log.txt"
