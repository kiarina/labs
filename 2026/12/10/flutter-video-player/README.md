# Playing a downloaded video file in a Flutter dialog: video_player 2.14.1 + fvp 0.40.0 on macOS, iOS, Android and Windows, next to ffmpeg_kit_flutter_new_min 3.6.7

手元に落としてある動画ファイルを、Flutter のアプリのダイアログで再生する（再生・一時停止、シークバー、全画面）ための
パッケージを選ぶ lab です（2026-12-10）。第一候補は、公式の `video_player` に FFmpeg を使う裏方の実装 `fvp` を差す形です。
使う側のアプリはすでに `ffmpeg_kit_flutter_new_min` 3.6.7 と `audioplayers` 6.8.1 を持っているので、同じプロセスで共存できるかも見ます。

## Purpose

1. 4 つの形式のローカルファイルを再生できるか: mp4（H.264 + AAC）、mp4（HEVC + AAC）、iPhone で撮ったような mov（HEVC、縦向きの回転の行列付き）、webm（VP9 + Opus）
2. 一時停止のまま真ん中へシークでき、位置と長さが読めるか。シーク後の画が変わるか
3. 全画面（画面いっぱいのルート）で表示できるか
4. リリースビルドがどれだけ大きくなるか（入れる前後を比べる）
5. `ffmpeg_kit_flutter_new_min` と `audioplayers` と、名前・シンボルがぶつからないか。同じプロセスで両方の FFmpeg を使えるか

`fvp` が条件を満たさなければ `media_kit` を比べる予定でした。満たしたので `media_kit` は大きさとライブラリの名前だけを見ました。

## Answer

- **`video_player` 2.14.1 + `fvp` 0.40.0（`fvp.registerWith()` で全 OS）で、4 つの OS・4 つの形式のすべてが再生・シーク・全画面で動いた。**
  回転の行列も 4 つの OS で反映された（mov が 1080x1920 の縦で出る）
- 公式の実装だけ（`fvp` を登録しない）の場合、macOS の AVFoundation は webm を開けない（`OSStatus -12847`）。Android の ExoPlayer は 4 つとも動いた。
  Windows には公式の実装がない（`fvp` を入れれば `registerWith()` なしでも Windows だけ `fvp` になる）
- **一時停止のままシークしたとき、位置は正しく変わるのに画が前のままのことがあった**（`fvp`。iOS の h264 で通常の順の 2 回とも、Windows の webm で 1 回。
  逆の順で流した iOS の回、macOS・Android のすべての回では起きなかった）。再生を再開すると正しい位置から進む
- 大きくなる量（`fvp` を入れる前 → 後。前は `ffmpeg_kit_flutter_new_min` + `audioplayers` だけの最小のアプリ）:

  | | 前 | `video_player` だけ | `video_player` + `fvp` | `media_kit` 一式 |
  |---|---|---|---|---|
  | macOS の .app（arm64 + x86_64） | 66.9 MB | +1.2 MB | **+30.3 MB** | +45.7 MB |
  | Android の APK（arm64-v8a） | 31.2 MB | +0.7 MB | **+14.2 MB** | +13.2 MB |
  | iOS の Runner.app（arm64、署名なし） | 28.4 MB | +0.6 MB | **+8.9 MB** | 測っていない |
  | Windows（x64、Release のフォルダ） | 測っていない | | `fvp` の DLL で約 18 MB | |

- **共存の衝突は起きなかった。** `fvp` の FFmpeg（libmdk 0.40.1 の中。libavcodec 63）と `ffmpeg_kit` の FFmpeg（n8.1.2、libavcodec 62）は、
  ファイルの名前が別で（`libffmpeg.so` / `libffmpeg.9.dylib` / `ffmpeg-9.dll` / iOS は `mdk.framework` の中に静的）、どの OS でも同じプロセスで両方が動いた。
  `ffmpeg_kit` を先に使う順と、動画を先に再生する順の両方で確かめた

## 方法

アプリ（`app/`）は、同梱した 4 本のクリップを起動時にアプリのデータのフォルダへ写し（ダウンロード済みのファイルの代わり）、
`VideoPlayerController.file` で開きます。`--dart-define=AUTO=true` では次を自動で流し、`VPLAB ...` の行を出します。

1. `ffmpeg_kit` で webm を `FFprobeKit.getMediaInformation`、HEVC を 1 秒デコード、`-version`。`audioplayers` で 1 秒の wav を最後まで鳴らす
2. クリップごとに: ダイアログを開く → 2.5 秒再生して一時停止 → 撮る（a）→ 長さの半分へ `seekTo` → 1.5 秒後に撮る（b）→ さらに 3 秒後に撮る（b2、後半の回だけ）→
   全画面のルートへ移って 1.5 秒再生して一時停止 → 撮る（c）
3. もう一度 1 を流す（動画の裏方が読み込まれた後でも `ffmpeg_kit` が動くか）

`--dart-define=VIDEO_FIRST=true` は 1 を飛ばし、動画を先に再生します。`--dart-define=REVERSE=true` はクリップを逆の順に流します。
`--dart-define=BACKEND=native` は `fvp.registerWith()` を呼ばず、公式の実装で動かします。

再生している画は直接見られないので、撮った画面で確かめます。クリップは `testsrc2`（左上に時刻が焼き込まれ、図形が動く）なので、
a と b の画が変われば、シークした位置の画が出ています。`scripts/seek-diff.sh` が a と b・b2 の違う画素の数（fuzz 5%）を出します。
画が追いつかないときは、進み具合の棒と時刻の文字だけが変わり、数千画素以下になります。

### 環境

| OS | 機械 | 撮り方 |
|---|---|---|
| macOS 27.2.1 | MacBook Pro M1 Max | リリースビルドの実行ファイルを直に起動し stdout を記録、`screencapture -l <窓の番号>` |
| iPadOS 27.2.1 | iPad Air（第 4 世代） | `devicectl device process launch --console`（iOS のリリースでは `print` が stdout に出ないので stderr へ書く）、`devicectl device capture screenshot` |
| Android 17 | Pixel 6 | `adb logcat`、`adb exec-out screencap` |
| Windows 11（10.0.26320） | Core i9-12900K・GeForce RTX 3080 Ti | ssh でビルドし、対話のスケジュールタスクで起動。記録はファイルへ、窓は `PrintWindow` |

Flutter 3.47.2（stable）。依存の版は `app/pubspec.lock` のとおりです（`video_player` 2.14.1、`video_player_avfoundation` 2.12.6、`video_player_android` 2.13.0、
`fvp` 0.40.0、`ffmpeg_kit_flutter_new_min` 3.6.7、`audioplayers` 6.8.1）。macOS・iOS は Swift Package Manager で解決されました（`fvp` の SwiftPM は mdk-sdk v0.40.1 の release を指す）。

### 入力

`scripts/make-clips.sh` が ffmpeg 9.1 で作ります（12 秒、30 fps、`app/assets/clips/`、Git には入れない）。

| ファイル | 中身 |
|---|---|
| `h264_aac.mp4` | 1280x720 H.264 High + AAC、faststart |
| `hevc_aac.mp4` | 1280x720 HEVC（`hvc1`）+ AAC |
| `iphone_hevc.mov` | 1920x1080 HEVC（`hvc1`）+ AAC、QuickTime、90 度の display matrix（縦で表示される） |
| `vp9_opus.webm` | 1280x720 VP9 + Opus |

本物の iPhone の動画（HDR・Dolby Vision、60 fps、可変フレームレート）ではありません。

## 結果

### 再生・シーク・全画面

`fvp`（`registerWith()` で全 OS）:

| | mp4 H.264 | mp4 HEVC | mov（iPhone 風） | webm VP9 |
|---|---|---|---|---|
| macOS | 再生・シーク・全画面 ○ | ○ | ○（縦） | ○ |
| iOS（iPad Air 4） | ○。ただし一時停止中のシークで画が残った（2/3 回） | ○ | ○（縦） | ○ |
| Android（Pixel 6） | ○ | ○ | ○（縦） | ○ |
| Windows | ○ | ○ | ○（縦） | ○。ただし一時停止中のシークで画が残った（1/2 回） |

公式の実装（`BACKEND=native`）:

| | mp4 H.264 | mp4 HEVC | mov | webm VP9 |
|---|---|---|---|---|
| macOS（AVFoundation） | ○ | ○ | ○（縦） | **開けない**（`Cannot Open: This media format is not supported`、`OSStatus -12847`） |
| Android（ExoPlayer） | ○ | ○ | ○（縦。`rotationCorrection=270`） | ○ |

iOS の公式の実装は流していません（macOS と同じ AVFoundation なので webm は開けない見込み）。

すべての回で、`seekTo(長さ/2)` の 1.5 秒後の `position` は目標と同じ値（6000 ms、webm は 6004 ms）でした。

### 一時停止中のシークで画が残る（`fvp`）

`results/seek-diff.txt` の a と b の違う画素の数:

- iOS の h264: 通常の順の 2 回とも 1,927 画素（棒と時刻の文字だけ）。4.5 秒後の b2 も 1,959 画素で、待っても追いつかなかった。
  逆の順の回では 40,699 画素で、画が変わった。ほかの形式は 40,000 画素以上
- Windows の webm: 動画を先に流した回で 793 画素。ほかの回（b2 を足した回）では 18,404 画素
- macOS・Android は、すべての回で変わった

どのクリップに出るかが順で変わるので、形式の問題ではなく、一時停止中のシークの後に新しいフレームが描かれないことがある、という振る舞いと読みます（原因は追っていません）。
全画面へ移って再生を再開した c では、どの回も正しい位置（7.3 秒前後）の画でした。

Windows の最初の回は、`PrintWindow` が最初の 9 枚で白い画を返しました（窓を `ShowWindow` で戻してから撮るように直した後の回は正常）。この回の a/b の比較は使っていません。

### 大きさ

`scripts/size-builds.sh` が、`flutter create` の最小のアプリに依存だけを足したものをリリースでビルドして測ります（`results/size.txt`）。
基準（base）は `ffmpeg_kit_flutter_new_min` 3.6.7 + `audioplayers` 6.8.1 です。

| | base | vp（+ `video_player`） | fvp（+ `video_player` + `fvp`） | mk（+ `media_kit` 1.2.6・`media_kit_video` 2.0.1・`media_kit_libs_video` 1.0.7） |
|---|---|---|---|---|
| macOS .app（KB） | 68,504 | 69,728 | 99,520 | 115,292 |
| Android APK arm64（bytes） | 31,153,980 | 31,875,464 | 45,376,307 | 44,313,274 |
| iOS Runner.app（KB） | 29,080 | 29,676 | 38,240 | – |

`fvp` が持ち込むもの:

- macOS: `mdk.framework`（28 MB。中に `libffmpeg.9.dylib` 20 MB、`libass`、`libdav1d`、`libmdk-braw`、`libmdk-r3d`）と `fvp.framework`。arm64 と x86_64 の両方
- iOS: `mdk.framework`（7.9 MB、FFmpeg は静的に入っていて `av_*` を外へ出していない）
- Android: `libmdk.so` 2.0 MB、`libffmpeg.so` 8.4 MB、`libass.so` 1.6 MB、`libc++_shared.so` 1.3 MB、`libfvp.so`
- Windows: `mdk.dll` 2.8 MB、`ffmpeg-9.dll` 12.8 MB、`libass.dll` 1.8 MB、`mdk-braw.dll`・`mdk-nvjp2k.dll`・`mdk-r3d.dll`、`fvp.dll`

### 共存

| OS | `ffmpeg_kit` が持つもの | `fvp` が持つもの | 同じプロセスで |
|---|---|---|---|
| macOS | `libavcodec.framework` など 7 つ（FFmpeg n8.1.2、libavcodec 62） | `mdk.framework/Versions/A/libffmpeg.9.dylib`（`av_*` を 1,040 個 export、libavcodec 63） | 両方の順で動いた |
| iOS | `libavcodec.xcframework` など | `mdk.framework` の中に静的（`av_*` は export なし） | 動画が先の順と通常の順で動いた |
| Android | `libavcodec.so` など（`libc++_shared.so` は持たない） | `libffmpeg.so`（`av_*` を 833 個 export）、`libmdk.so` は `libffmpeg.so` を NEEDED に持たない（実行時に開く） | 両方の順で動いた |
| Windows | `avcodec-62.dll` など + mingw のランタイム | `ffmpeg-9.dll` | 両方の順で動いた |

ファイルの名前はどの OS でも重なりませんでした。Android のビルドで `libc++_shared.so` の重複の警告・失敗もありませんでした（`ffmpeg_kit` 側が持たないため）。
macOS・iOS は 2 段の名前空間で、各ライブラリは自分がリンクした先のシンボルを使うので、同じ `av_*` が 2 つあっても混ざらないと読みます。
`media_kit` も、Android は `libmpv.so` に FFmpeg を閉じ込め、macOS は `Avcodec.framework`（大文字）のように名前が別で、ビルドは通りました（再生は試していない）。

## 限界・未確認

- 本物の iPhone の動画（HDR・Dolby Vision・60 fps・可変フレームレート）、長い動画、大きい解像度、音声の出力は確かめていない（音は鳴っているかを聞いていない）
- 一時停止中のシークで画が残る件は、回数が少なく、条件を絞れていない。回避の手（シークの後に少し再生して止める、など）も試していない
- Android で「動画が先」の回でも、`ffmpeg_kit` のネイティブのライブラリが起動時（プラグインの登録時）にすでに読み込まれていたかは確かめていない（iOS は記録から後で読み込まれたと分かる）
- Android・Windows の `fvp` は、ビルドのときに mdk-sdk の **nightly** を sourceforge から取ります（`FVP_DEPS_URL`・`FVP_DEPS_SHA256` を指定しない限り）。
  この lab の Windows のビルドでは、その日の 02:37 付けの DLL が入りました。macOS・iOS（SwiftPM）は v0.40.1 の release を指します
- Windows・iOS の公式の実装の大きさ、Windows の base との差は測っていない
- `media_kit` は再生を試していない

## 実行

```sh
scripts/make-clips.sh                                     # クリップを作る
cd app
flutter build macos --release --dart-define=BACKEND=fvp --dart-define=AUTO=true
../scripts/drive-macos.sh fvp                             # work/results/macos-fvp/
flutter build apk --release --split-per-abi --target-platform android-arm64 --dart-define=BACKEND=fvp --dart-define=AUTO=true
../scripts/drive-android.sh <adb serial> fvp
flutter build ios --release --dart-define=BACKEND=fvp --dart-define=AUTO=true
../scripts/drive-ios.sh <device udid> fvp
cd ..
WIN_HOST=user@windows-pc tools/windows/drive.sh fvp --dart-define=BACKEND=fvp --dart-define=AUTO=true
scripts/sheet.sh work/results/<run>                       # 一覧の画像
scripts/seek-diff.sh work/results/<run>                   # シークの前後の画素の差
scripts/size-builds.sh <base|vp|fvp|mk> <macos|apk|ios>   # 大きさ
```

`results/` に、各回の `VPLAB` の行（`*.log`）、一覧の画像（`*-sheet.jpg`。行がクリップ、列が a・b・(b2)・c）、`seek-diff.txt`、`size.txt` を置いています。
