// The lab's WorldView under the Linux desktop embedder on a private X server.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:spirit_canvas/canvas/canvas_model.dart';
import 'package:spirit_canvas/canvas/world_view.dart';
import 'package:webview_flutter/webview_flutter.dart';

Future<void> main() async {
  try {
    if (Platform.environment['PROBE_WEBVIEW'] == '1') {
      WidgetsFlutterBinding.ensureInitialized();
      final controller = WebViewController();
      await controller.loadHtmlString('<p>linux</p>');
      stdout.writeln('WebViewController loaded');
      exit(0);
    }
    final folder = Directory(Platform.environment['PROBE_OUTPUT']!);
    final restore = Platform.environment['PROBE_RESTORE'] == '1';
    final file = File('${folder.path}/scene.json');
    if (!restore) {
      await file.writeAsString(
        jsonEncode([
          {
            'id': 'world',
            'type': 'world',
            'sky': '#263a52',
            'cam_x': 0,
            'cam_y': 1,
            'cam_z': -3,
            'look_x': 0,
            'look_y': 1,
            'look_z': 0,
            'fov': 40,
            'shadows': false,
          },
          {
            'id': 'box',
            'type': 'box',
            'in': 'world',
            'w': 1,
            'h': 1,
            'd': 1,
            'x': 0,
            'y': 0.5,
            'z': 0,
            'color': '#ff1515',
            'glow': true,
          },
        ]),
      );
    }
    final items = (jsonDecode(await file.readAsString()) as List)
        .cast<Map<String, dynamic>>();
    final controller = CanvasController()..put(items);
    final key = GlobalKey();
    runApp(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 180,
              height: 150,
              child: WorldView(
                world: controller.elements['world']!,
                controller: controller,
                panel: (_) => const SizedBox(),
              ),
            ),
          ),
        ),
      ),
    );
    final timer = Stopwatch()..start();
    while (timer.elapsed.inSeconds < 12) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final obj = key.currentContext?.findRenderObject();
      if (obj is! RenderRepaintBoundary) continue;
      final image = await obj.toImage();
      final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final rgba = raw.buffer.asUint8List();
      var red = 0;
      for (var i = 0; i < rgba.length; i += 4) {
        if (rgba[i] > 90 &&
            rgba[i] > rgba[i + 1] * 1.8 &&
            rgba[i] > rgba[i + 2] * 1.8)
          red++;
      }
      if (red > 100) {
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File('${folder.path}/${restore ? 'restore' : 'create'}.png')
            .writeAsBytes(png.buffer.asUint8List());
        stdout.writeln(
          jsonEncode({
            'red': red,
            'width': image.width,
            'height': image.height,
            'elapsedMs': timer.elapsedMilliseconds,
            'display': Platform.environment['DISPLAY'],
          }),
        );
        image.dispose();
        exit(0);
      }
      image.dispose();
    }
    throw StateError('red box never appeared');
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exit(1);
  }
}
