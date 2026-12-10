#!/usr/bin/env bash
# Install the arm64 release APK on a device, run AUTO mode, screenshot at each "SHOT" line.
# usage: scripts/drive-android.sh <serial> <label>
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$PATH:$HOME/Library/Android/sdk/platform-tools"
serial="$1"; label="$2"
pkg=dev.kiarina.labs.video_player_lab
out="$here/work/results/android-$label"
mkdir -p "$out"
adb -s "$serial" install -r "$here/app/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk" || exit 1
adb -s "$serial" shell am force-stop $pkg
adb -s "$serial" logcat -c
adb -s "$serial" shell am start -n $pkg/.MainActivity >/dev/null
adb -s "$serial" logcat -v brief flutter:I '*:S' > "$out/log.txt" 2>&1 &
lpid=$!
seen=0
for _ in $(seq 1 300); do
  sleep 0.5
  total=$(grep -c 'VPLAB SHOT ' "$out/log.txt")
  while [ "$seen" -lt "$total" ]; do
    seen=$((seen+1))
    name=$(grep 'VPLAB SHOT ' "$out/log.txt" | sed -n "${seen}p" | awk '{print $NF}')
    sleep 0.5
    adb -s "$serial" exec-out screencap -p > "$out/$name.png"
  done
  grep -q 'VPLAB DONE' "$out/log.txt" && break
done
kill $lpid 2>/dev/null
adb -s "$serial" logcat -d | grep -E "AndroidRuntime|FATAL|linker" | tail -20 > "$out/crash.txt"
grep VPLAB "$out/log.txt"
