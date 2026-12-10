#!/usr/bin/env bash
# Ship app/ to a Windows PC over ssh, build release with the given defines, run it on the
# interactive desktop (scheduled task), and bring back log + screenshots.
# usage: WIN_HOST=user@host tools/windows/drive.sh <label> [--dart-define=...]...
set -euo pipefail
: "${WIN_HOST:?set WIN_HOST, e.g. user@windows-pc}"
label="$1"; shift
LAB="$(cd "$(dirname "$0")/../.." && pwd)"
WIN_DIR="C:\\Users\\$(echo "$WIN_HOST" | cut -d@ -f1)\\labtmp_video"
ssh_() { ssh -o LogLevel=ERROR "$WIN_HOST" "$@"; }
out="$LAB/work/results/windows-$label"; mkdir -p "$out"
tgz="$(mktemp).tgz"
(cd "$LAB" && COPYFILE_DISABLE=1 tar czf "$tgz" --exclude app/build --exclude app/.dart_tool \
  --exclude app/ios --exclude app/android --exclude app/macos app tools/windows/run.ps1)
ssh_ "if exist $WIN_DIR rmdir /s /q $WIN_DIR" || true
ssh_ "mkdir $WIN_DIR"
scp -q -o LogLevel=ERROR "$tgz" "$WIN_HOST:$(basename "$WIN_DIR")/app.tgz"
ssh_ "cd $WIN_DIR && tar xzf app.tgz && cd app && flutter pub get >nul"
ssh_ "cd $WIN_DIR\\app && cmd /c \"flutter build windows --release $* > $WIN_DIR\\build.log 2>&1\"" || { ssh_ "type $WIN_DIR\\build.log" | tail -40; exit 1; }
printf 'powershell -NoProfile -ExecutionPolicy Bypass -File "%s\\tools\\windows\\run.ps1" -Dir "%s"\r\n' "$WIN_DIR" "$WIN_DIR" > "$out/run.cmd"
scp -q -o LogLevel=ERROR "$out/run.cmd" "$WIN_HOST:$(basename "$WIN_DIR")/run.cmd"
ssh_ "schtasks /create /tn VideoLab /tr $WIN_DIR\\run.cmd /sc once /st 23:59 /it /f >nul && schtasks /run /tn VideoLab >nul"
for _ in $(seq 1 100); do
  sleep 5
  ssh_ "if exist $WIN_DIR\\log.txt type $WIN_DIR\\log.txt" > "$out/log.txt" || true
  grep -q 'RUNNER_END' "$out/log.txt" && break
done
ssh_ "taskkill /im video_player_lab.exe /f >nul 2>&1 & schtasks /delete /tn VideoLab /f >nul" || true
# the first tar right after the run has failed with no message; retry
for _ in 1 2 3; do sleep 3; ssh_ "cd $WIN_DIR && tar czf shots.tgz shots" && break; done
scp -q -o LogLevel=ERROR "$WIN_HOST:$(basename "$WIN_DIR")/shots.tgz" "$out/"
tar xzf "$out/shots.tgz" -C "$out" && mv "$out"/shots/* "$out"/ && rmdir "$out/shots" && rm "$out/shots.tgz"
ssh_ "type $WIN_DIR\\build.log" > "$out/build.log" || true
cat "$out/log.txt"
