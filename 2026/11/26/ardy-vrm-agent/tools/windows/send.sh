#!/usr/bin/env bash
# Sends the app sources, the built bridge page (web/dist) and the VRM to a
# Windows machine. Usage: HOST=kiarina@<host> tools/windows/send.sh
# app/macos is left out: its ephemeral folder holds symlinks, and the build
# hooks crash on links in the app (UnimplementedError in wrapLink).
# Then run tools\windows\build.cmd and run.cmd there as interactive
# scheduled tasks (schtasks /create ... /it): an ssh session can neither
# follow the plugin symlinks nor show a window.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${HOST:?set HOST=user@host}"
DEST="${DEST:-C:/Users/${HOST%@*}/labtmp/ardy}"
[ -f web/dist/index.html ] || (cd web && npm ci --no-audit --no-fund && npm run build)
ssh "$HOST" "if not exist \"${DEST//\//\\}\" mkdir \"${DEST//\//\\}\""
COPYFILE_DISABLE=1 tar -czf - \
  --exclude app/build --exclude app/.dart_tool --exclude app/macos \
  --exclude app/flutter_scene_generated --exclude app/windows/flutter/ephemeral \
  app tools web/dist bench_streams.py \
  -C work/assets Seed-san.vrm |
  ssh "$HOST" "tar -xzf - -C ${DEST}"
