#!/usr/bin/env bash
# Run from a checkout with the locked Flutter dependencies resolved in app/.
# Optional second argument: lab debug APK with flutter_scene shader assets.
set -euo pipefail
: "${FLUTTER_ROOT:?path to the Flutter SDK used to prepare app/.dart_tool}"
probe_dir=$(cd "$(dirname "$0")" && pwd)
lab_dir=$(cd "$probe_dir/../../.." && pwd)
out=${1:?new output directory}
mkdir "$out"
out=$(cd "$out" && pwd)
engine=$(cat "$FLUTTER_ROOT/bin/cache/engine.stamp")
machine=$(docker run --rm --network none debian:trixie-slim uname -m)
case "$machine" in
  aarch64) arch=arm64 ;;
  x86_64) arch=x64 ;;
  *) echo "Unsupported architecture: $machine" >&2; exit 1 ;;
esac
base="https://storage.googleapis.com/flutter_infra_release/flutter/$engine"
curl -fsSL "$base/linux-$arch/artifacts.zip" -o "$out/engine.zip"
curl -fsSL "$base/linux-$arch-debug/linux-$arch-flutter-gtk.zip" -o "$out/gtk.zip"
unzip -q "$out/engine.zip" -d "$out/engine"
unzip -q "$out/gtk.zip" -d "$out/gtk"
mkdir -p "$out/gtk-assets" "$out/test-out" "$out/gtk-out"
dart_bin="$FLUTTER_ROOT/bin/cache/dart-sdk/bin"
compile() {
  "$dart_bin/dartaotruntime" "$dart_bin/snapshots/frontend_server_aot.dart.snapshot" \
    --sdk-root "$FLUTTER_ROOT/bin/cache/artifacts/engine/common/flutter_patched_sdk/" \
    --target=flutter --packages "$lab_dir/app/.dart_tool/package_config.json" \
    --output-dill "$2" "$1"
}
compile "$probe_dir/linux_frame.dart" "$out/gtk-assets/kernel_blob.bin" > "$out/compile.log"
if [[ -n "${2:-}" ]]; then
  mkdir -p "$out/world-assets" "$out/world-out" "$out/world-test-out"
  unzip -q "$2" 'assets/flutter_assets/packages/*' 'assets/flutter_assets/AssetManifest.bin' -d "$out/world-assets"
  # flutter_scene's pinned manifest selects opengl_es_vulkan for both Android and Linux.
  compile "$probe_dir/linux_world.dart" "$out/world-assets/assets/flutter_assets/kernel_blob.bin" > "$out/compile-world.log"
fi
for restore in 0 1; do
  docker run --rm --network none -v "$out:/probe:ro" -v "$out/test-out:/output" \
    -e PROBE_OUTPUT=/output -e PROBE_RESTORE="$restore" debian:trixie-slim \
    /probe/engine/flutter_tester --disable-vm-service --enable-software-rendering --run-forever \
    /probe/gtk-assets/kernel_blob.bin
done
cp "$probe_dir/linux_gtk.c" "$out/"
docker run --rm -v "$out:/probe" debian:trixie-slim sh -eu -c '
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -yqq --no-install-recommends \
    gcc pkg-config libgtk-3-dev xvfb xauth libgl1-mesa-dri libegl1 libgl1 \
    mesa-vulkan-drivers libvulkan1 >/probe/gtk-install.log
  gcc -I/probe/gtk /probe/linux_gtk.c -L/probe/gtk -lflutter_linux_gtk \
    $(pkg-config --cflags --libs gtk+-3.0) -Wl,-rpath,/probe/gtk -o /probe/desktop
  code=0
  /probe/desktop /probe/gtk-assets /probe/engine/icudtl.dat || code=$?
  test "$code" = 2
  gpu_assets=/probe/world-assets/assets/flutter_assets
  for restore in 0 1; do
    PROBE_OUTPUT=/probe/gtk-out PROBE_RESTORE="$restore" LIBGL_ALWAYS_SOFTWARE=1 \
      xvfb-run -a timeout 25 /probe/desktop /probe/gtk-assets /probe/engine/icudtl.dat
    if test -d "$gpu_assets"; then
      PROBE_GPU=1 PROBE_OUTPUT=/probe/world-out PROBE_RESTORE="$restore" LIBGL_ALWAYS_SOFTWARE=1 \
        xvfb-run -a timeout 25 /probe/desktop "$gpu_assets" /probe/engine/icudtl.dat
      mkdir -p /tmp/vk-runtime && chmod 700 /tmp/vk-runtime
      env -u DISPLAY -u WAYLAND_DISPLAY XDG_RUNTIME_DIR=/tmp/vk-runtime \
        PROBE_OUTPUT=/probe/world-test-out PROBE_RESTORE="$restore" \
        timeout 25 /probe/engine/flutter_tester --disable-vm-service --enable-flutter-gpu \
        --enable-impeller --flutter-assets-dir="$gpu_assets" --run-forever "$gpu_assets/kernel_blob.bin"
    fi
  done
  if test -d "$gpu_assets"; then
    # The current lab dependencies register no native Linux WebView implementation.
    code=0
    PROBE_WEBVIEW=1 PROBE_GPU=1 LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a timeout 15 \
      /probe/desktop "$gpu_assets" /probe/engine/icudtl.dat >/probe/web-gtk.log 2>&1 || code=$?
    test "$code" = 1 && grep -F "WebViewPlatform.instance != null" /probe/web-gtk.log
  fi
'
for target in test-out gtk-out; do
  cmp "$out/$target/create.png" "$out/$target/restore.png"
done
if [[ -d "$out/world-out" ]]; then
  uv run --with pillow python "$probe_dir/compare_3d.py" "$out/world-out" "$out/world-test-out"
fi
