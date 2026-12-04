// A cold Flutter widget tree in the Linux test embedder. Uses no host display.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  try {
    final dir = Directory(Platform.environment['PROBE_OUTPUT']!);
    final path = File('${dir.path}/scene.json');
    final restore = Platform.environment['PROBE_RESTORE'] == '1';
    if (!restore) {
      final scene = {'background': 0xff1844b8, 'card': 0xff00dd44, 'left': 20};
      await path.writeAsString(jsonEncode(scene));
    }
    final scene = jsonDecode(await path.readAsString()) as Map;
    final key = GlobalKey();
    FlutterError.onError = (details) {
      stderr.writeln(details.exceptionAsString());
      stderr.writeln(details.stack);
    };
    runApp(
      Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 96,
            height: 64,
            child: ColoredBox(
              color: Color(scene['background'] as int),
              child: Stack(
                alignment: Alignment.topLeft,
                children: [
                  Positioned(
                    left: (scene['left'] as int).toDouble(),
                    top: 16,
                    width: 40,
                    height: 24,
                    child: ColoredBox(color: Color(scene['card'] as int)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final frame = await boundary.toImage();
    final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
    frame.dispose();
    final name = restore ? 'restore' : 'create';
    await File('${dir.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    stdout.writeln(
      jsonEncode({
        'phase': name,
        'display': Platform.environment['DISPLAY'],
        'wayland': Platform.environment['WAYLAND_DISPLAY'],
        'pid': pid,
        'width': boundary.size.width,
        'height': boundary.size.height,
      }),
    );
    exit(0);
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exit(1);
  }
}
