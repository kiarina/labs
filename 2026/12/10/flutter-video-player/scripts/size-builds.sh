#!/usr/bin/env bash
# Release-build size with and without the video packages.
# Variants (all include the app's existing native deps: ffmpeg_kit_flutter_new_min 3.6.7, audioplayers 6.8.1):
#   base  : those two only
#   vp    : base + video_player (official implementations)
#   fvp   : base + video_player + fvp
#   mk    : base + media_kit + media_kit_video + media_kit_libs_video
# usage: scripts/size-builds.sh <variant> <macos|apk|ios>...
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
v="$1"; shift
d="$here/work/size/$v"
if [ ! -d "$d" ]; then
  mkdir -p "$here/work/size"
  flutter create --org dev.kiarina.labs --project-name size_$v --platforms macos,ios,android "$d" >/dev/null
  rm -f "$d/test/widget_test.dart"
  cd "$d"
  deps=(ffmpeg_kit_flutter_new_min:3.6.7 audioplayers:6.8.1)
  case "$v" in
    vp) deps+=(video_player:2.14.1) ;;
    fvp) deps+=(video_player:2.14.1 fvp:0.40.0) ;;
    mk) deps+=(media_kit media_kit_video media_kit_libs_video) ;;
  esac
  flutter pub add "${deps[@]}" >/dev/null
  imports="import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:audioplayers/audioplayers.dart';"
  body="FFmpegKit.execute('-version'); AudioPlayer();"
  case "$v" in
    vp) imports+="
import 'package:video_player/video_player.dart';"; body+=" VideoPlayerController.networkUrl(Uri.parse('x')).initialize();" ;;
    fvp) imports+="
import 'package:video_player/video_player.dart';
import 'package:fvp/fvp.dart' as fvp;"; body+=" fvp.registerWith(); VideoPlayerController.networkUrl(Uri.parse('x')).initialize();" ;;
    mk) imports+="
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';"; body+=" MediaKit.ensureInitialized(); VideoController(Player());" ;;
  esac
  cat > lib/main.dart <<DART
import 'package:flutter/material.dart';
$imports

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (DateTime.now().year < 2000) { $body }
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('size')))));
}
DART
  # match the app's deployment targets
  sed -i '' 's/MACOSX_DEPLOYMENT_TARGET = [0-9.]*;/MACOSX_DEPLOYMENT_TARGET = 14.0;/' macos/Runner.xcodeproj/project.pbxproj
  sed -i '' 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]*;/IPHONEOS_DEPLOYMENT_TARGET = 16.0;/' ios/Runner.xcodeproj/project.pbxproj
fi
cd "$d"
for t in "$@"; do
  case "$t" in
    macos) flutter build macos --release >/dev/null
      echo "$v macos app_kb=$(du -sk build/macos/Build/Products/Release/size_$v.app | cut -f1)" ;;
    apk) flutter build apk --release --split-per-abi --target-platform android-arm64 >/dev/null
      echo "$v apk_arm64_bytes=$(stat -f %z build/app/outputs/flutter-apk/app-arm64-v8a-release.apk)" ;;
    ios) flutter build ios --release --no-codesign >/dev/null
      echo "$v ios_app_kb=$(du -sk build/ios/iphoneos/Runner.app | cut -f1)" ;;
  esac
done
