# Model-free Linux and windowless Android probes

Use the lab’s locked Flutter SDK and resolved app dependencies. Run the commands below from the lab directory.

## Linux

Set `FLUTTER_ROOT` to the SDK directory and run:

```sh
tools/virtual_device/headless/linux.sh /tmp/new-linux-result path/to/lab-app-debug.apk
```

The APK supplies only assets for the 3D run. This revision of flutter_scene targets the same OpenGL ES / Vulkan shaders on Android and Linux. The script compiles a fresh kernel for the lab's Dart source and downloads the Linux engine matching the SDK revision. Omit the APK for the 2D-only check. Docker, curl and unzip are required. The 3D image comparison also uses uv and Pillow.

Each renderer starts in a new process, restores scene JSON and compares PNGs. The test embedder runs without X or Wayland, using software rasterization for 2D and Mesa software Vulkan for the lab's 3D WorldView. The ordinary GTK runner checks startup without a display, then uses a private Xvfb display and software GL. A separate GTK run checks the installed WebViewController dependency. Static 2D must restore byte-for-byte. For 3D, the red silhouette must be identical and each channel may differ by at most one level. The full rerun observed a one-level difference in 138 of 27,000 pixels in software Vulkan.

## Android

Use two fresh, disposable arm64 emulators with distinct data directories. The tested job cold-booted two API 33 Google APIs arm64-v8a guests with a Pixel 6 profile. Use a new ANDROID_AVD_HOME and available console ports. For each guest run avdmanager create avd then launch the emulator, for example:

```sh
export ANDROID_AVD_HOME="$(mktemp -d)"
for pair in CanvasA:5632 CanvasB:5634; do
  name=${pair%:*}
  port=${pair#*:}
  echo no | avdmanager create avd --name "$name" --device pixel_6 \
    --package 'system-images;android-33;google_apis;arm64-v8a'
  emulator -avd "$name" -port "$port" -no-window -no-snapshot -no-audio \
    -no-boot-anim -gpu swiftshader_indirect >"$ANDROID_AVD_HOME/$name.log" 2>&1 &
done
```

Build the original APK in a disposable copy of the app directory. The fresh guests have no Codex executable. The probes use the lab's local control port with no model running.

```sh
flutter build apk --debug --target-platform android-arm64 \
  --dart-define=CONTROL_PORT=8814 --dart-define=SAVED_SCENES_DIR=@app/files/saved \
  --dart-define=LOG_DIR=@app/files
```

Wait for sys.boot_completed to return 1 on both guests. Install the APK and start the app on both guests, then run these commands from the lab directory:

```sh
for guest in emulator-5632 emulator-5634; do
  adb -s "$guest" install path/to/app-debug.apk
  adb -s "$guest" shell am start -W -n dev.kiarina.labs.spirit_canvas/.MainActivity
done
port_a=$(adb -s emulator-5632 forward tcp:0 tcp:8814)
port_b=$(adb -s emulator-5634 forward tcp:0 tcp:8814)
scripts=tools/virtual_device/headless
uv run --with pillow python "$scripts/android_canvas.py" \
  --adb "$(command -v adb)" --serial emulator-5632 --port "$port_a" --out output-single
uv run --with pillow python "$scripts/android_dual.py" \
  --adb "$(command -v adb)" --a-serial emulator-5632 --a-port "$port_a" \
  --b-serial emulator-5634 --b-port "$port_b" --out output-dual
```

Each output directory must be new. The first run makes the fixture for the second. The dual test taps B's Web button through ADB, changes A's 3D box, switches A's chat/canvas views, saves another scene and restores the first after process death. It checks B's page identity, state, image and private scene list.

Run the optional guest-sleep experiment last, while the restored page is open. It sleeps the specified disposable Android guest, edits the live DOM, attempts a fresh capture and wakes the guest. The tested image crashed in the raster thread on capture. Inspect its crash buffer with adb logcat -b crash -d. Stop both dedicated emulators after measurements.

```sh
uv run --with pillow python "$scripts/android_guest_sleep.py" \
  --adb "$(command -v adb)" --serial emulator-5632 --port "$port_a" --out output-sleep
adb -s emulator-5632 emu kill
adb -s emulator-5634 emu kill
```
