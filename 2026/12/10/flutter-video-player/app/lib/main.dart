// Video player lab: play local files in a dialog (play/pause, seek bar, full
// screen) with video_player, optionally backed by fvp (libmdk + FFmpeg).
//
// --dart-define=BACKEND=fvp     fvp.registerWith() for every platform
// --dart-define=BACKEND=native  official implementations (fvp only where none exists: Windows/Linux)
// --dart-define=AUTO=true       run the scripted check and print "VPLAB ..." lines
// --dart-define=VIDEO_FIRST=true  play the clips before ffmpeg_kit is first used
// --dart-define=REVERSE=true    play the clips in reverse order
import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

const backend = String.fromEnvironment('BACKEND', defaultValue: 'fvp');
const auto = bool.fromEnvironment('AUTO');
// VIDEO_FIRST=true: play videos before ffmpeg_kit is first used in the process.
const videoFirst = bool.fromEnvironment('VIDEO_FIRST');
// REVERSE=true: play the clips in reverse order (is a quirk tied to the clip or to the first player?)
const reverse = bool.fromEnvironment('REVERSE');
const clipNames = [
  'h264_aac.mp4',
  'hevc_aac.mp4',
  'iphone_hevc.mov',
  'vp9_opus.webm',
];

void log(String s) {
  // iOS release builds send print() to os_log only; stderr reaches
  // `devicectl device process launch --console`.
  final file = Platform.environment['VPLAB_LOG'];
  if (file != null) {
    // Windows GUI apps have no stdout to collect: append to a file instead.
    File(file).writeAsStringSync('VPLAB $s\n', mode: FileMode.append, flush: true);
  }
  if (Platform.isIOS) {
    stderr.writeln('flutter: VPLAB $s');
  } else {
    // ignore: avoid_print
    print('VPLAB $s');
  }
}

final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (backend == 'fvp') fvp.registerWith();
  log('start backend=$backend os=${Platform.operatingSystem}');
  runApp(const LabApp());
}

/// Copies the bundled clips to app storage, like a file the app downloaded.
Future<List<File>> prepareClips() async {
  final dir = Directory('${(await getApplicationSupportDirectory()).path}/clips');
  await dir.create(recursive: true);
  final files = <File>[];
  for (final name in clipNames) {
    final f = File('${dir.path}/$name');
    if (!f.existsSync()) {
      final data = await rootBundle.load('assets/clips/$name');
      await f.writeAsBytes(data.buffer.asUint8List(), flush: true);
    }
    files.add(f);
  }
  return files;
}

class LabApp extends StatelessWidget {
  const LabApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        navigatorKey: navigatorKey,
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.teal),
        home: const HomePage(),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<File> clips = [];
  String status = 'preparing';

  @override
  void initState() {
    super.initState();
    () async {
      clips = await prepareClips();
      setState(() => status = 'ready');
      if (auto) unawaited(runAuto());
    }();
  }

  Future<void> coexistenceCheck() async {
    // ffmpeg_kit in the same process as fvp's FFmpeg.
    final probe = await FFprobeKit.getMediaInformation(clips[3].path);
    final info = probe.getMediaInformation();
    log('ffprobe webm duration=${info?.getDuration()} format=${info?.getFormat()}');
    final s = await FFmpegKit.execute('-v error -i "${clips[1].path}" -t 1 -f null -');
    final rc = await s.getReturnCode();
    log('ffmpeg decode hevc rc=${rc?.getValue()} ok=${ReturnCode.isSuccess(rc)}');
    final version = await FFmpegKitConfigVersion.get();
    log('ffmpeg_kit ffmpeg version=$version');
    // audioplayers in the same process.
    final player = AudioPlayer();
    final done = Completer<void>();
    final sub = player.onPlayerComplete.listen((_) => done.complete());
    final t0 = DateTime.now();
    await player.play(AssetSource('tone.wav'));
    await done.future.timeout(const Duration(seconds: 5), onTimeout: () {
      log('audioplayers timeout');
    });
    log('audioplayers complete ms=${DateTime.now().difference(t0).inMilliseconds}');
    await sub.cancel();
    await player.dispose();
  }

  Future<void> runAuto() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!videoFirst) {
      try {
        await coexistenceCheck();
      } catch (e) {
        log('coexistence error $e');
      }
    }
    for (final f in reverse ? clips.reversed : clips) {
      final name = f.uri.pathSegments.last;
      final ctx = navigatorKey.currentContext!;
      final key = GlobalKey<PlayerDialogState>();
      unawaited(showDialog<void>(
        context: ctx,
        builder: (_) => PlayerDialog(key: key, file: f),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final st = key.currentState!;
      final ok = await st.ready.future
          .timeout(const Duration(seconds: 10), onTimeout: () => false);
      final c = st.controller;
      if (!ok) {
        log('clip=$name result=init_failed error=${c.value.errorDescription}');
        navigatorKey.currentState!.pop();
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      log('clip=$name init size=${c.value.size.width.toInt()}x${c.value.size.height.toInt()} duration=${c.value.duration.inMilliseconds} '
          'rotation=${c.value.rotationCorrection}');
      await c.play();
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      await c.pause();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      log('clip=$name playing_pos=${c.value.position.inMilliseconds} '
          'error=${c.value.hasError ? c.value.errorDescription : null}');
      log('SHOT $name-a');
      await Future<void>.delayed(const Duration(seconds: 3));
      final target = c.value.duration ~/ 2;
      final t0 = DateTime.now();
      await c.seekTo(target);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      log('clip=$name seek target=${target.inMilliseconds} pos=${c.value.position.inMilliseconds} '
          'took_ms=${DateTime.now().difference(t0).inMilliseconds - 1500}');
      log('SHOT $name-b');
      await Future<void>.delayed(const Duration(seconds: 3));
      // still paused: has the frame caught up with the seek a few seconds later?
      log('SHOT $name-b2');
      await Future<void>.delayed(const Duration(seconds: 2));
      // full screen
      unawaited(st.openFullScreen());
      await c.play();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await c.pause();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      log('clip=$name fullscreen pos=${c.value.position.inMilliseconds}');
      log('SHOT $name-c');
      await Future<void>.delayed(const Duration(seconds: 3));
      navigatorKey.currentState!.pop(); // full screen
      await Future<void>.delayed(const Duration(milliseconds: 500));
      navigatorKey.currentState!.pop(); // dialog
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    try {
      await coexistenceCheck(); // again, now that the video backend is loaded
    } catch (e) {
      log('coexistence error $e');
    }
    log('DONE');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('video lab ($backend)')),
        body: ListView(children: [
          ListTile(title: Text(status)),
          for (final f in clips)
            ListTile(
              leading: const Icon(Icons.movie),
              title: Text(f.uri.pathSegments.last),
              subtitle: Text('${f.lengthSync()} bytes'),
              onTap: () => showDialog<void>(
                  context: context, builder: (_) => PlayerDialog(file: f)),
            ),
        ]),
      );
}

class FFmpegKitConfigVersion {
  static Future<String?> get() async {
    try {
      final s = await FFmpegKit.execute('-version');
      final out = await s.getOutput();
      return out?.split('\n').first;
    } catch (e) {
      return 'error $e';
    }
  }
}

String fmt(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

class PlayerDialog extends StatefulWidget {
  const PlayerDialog({super.key, required this.file});
  final File file;
  @override
  State<PlayerDialog> createState() => PlayerDialogState();
}

class PlayerDialogState extends State<PlayerDialog> {
  late final VideoPlayerController controller;
  final ready = Completer<bool>();

  @override
  void initState() {
    super.initState();
    controller = VideoPlayerController.file(widget.file)
      ..addListener(() {
        if (mounted) setState(() {});
      });
    controller.initialize().then((_) {
      if (!ready.isCompleted) ready.complete(true);
    }, onError: (Object e) {
      log('init error ${widget.file.path.split('/').last}: $e');
      if (!ready.isCompleted) ready.complete(false);
    });
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> openFullScreen() async {
    if (Platform.isAndroid || Platform.isIOS) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    await navigatorKey.currentState!.push(PageRouteBuilder<void>(
      opaque: true,
      pageBuilder: (_, _, _) => FullScreenPlayer(controller: controller),
    ));
    if (Platform.isAndroid || Platform.isIOS) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = controller.value;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(widget.file.uri.pathSegments.last),
          const SizedBox(height: 8),
          Flexible(
            child: v.isInitialized
                ? AspectRatio(
                    aspectRatio: v.aspectRatio, child: VideoPlayer(controller))
                : SizedBox(
                    height: 200,
                    child: Center(
                        child: v.hasError
                            ? Text('error: ${v.errorDescription}')
                            : const CircularProgressIndicator())),
          ),
          const SizedBox(height: 8),
          VideoProgressIndicator(controller,
              allowScrubbing: true,
              padding: const EdgeInsets.symmetric(vertical: 8)),
          Row(children: [
            IconButton(
              icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow),
              onPressed: () => v.isPlaying ? controller.pause() : controller.play(),
            ),
            Text('${fmt(v.position)} / ${fmt(v.duration)}'),
            const Spacer(),
            IconButton(
                icon: const Icon(Icons.fullscreen), onPressed: openFullScreen),
            IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop()),
          ]),
        ]),
      ),
    );
  }
}

class FullScreenPlayer extends StatefulWidget {
  const FullScreenPlayer({super.key, required this.controller});
  final VideoPlayerController controller;
  @override
  State<FullScreenPlayer> createState() => _FullScreenPlayerState();
}

class _FullScreenPlayerState extends State<FullScreenPlayer> {
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        Center(
            child: AspectRatio(
                aspectRatio: c.value.aspectRatio, child: VideoPlayer(c))),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: VideoProgressIndicator(c, allowScrubbing: true),
        ),
        Positioned(
          top: 24,
          right: 8,
          child: IconButton(
              color: Colors.white,
              icon: const Icon(Icons.fullscreen_exit),
              onPressed: () => Navigator.of(context).pop()),
        ),
      ]),
    );
  }
}
