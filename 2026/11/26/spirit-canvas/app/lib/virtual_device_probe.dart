import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'canvas/behaviors.dart';
import 'canvas/canvas_model.dart';
import 'canvas/canvas_view.dart';
import 'canvas/web_host.dart';
import 'media.dart';

/// Loopback control of a real lab renderer, with no Spirit or user device.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await WebHost.instance.start();
  final device = _Device();
  final listener = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    int.parse(env('CONTROL_PORT', '18785')),
  );
  runApp(
    MaterialApp(
      home: Scaffold(
        body: CanvasView(controller: device.canvas, boundaryKey: device.shot),
      ),
    ),
  );
  WidgetsBinding.instance.addPersistentFrameCallback((_) => device.frames++);
  if (Platform.environment['VIRTUAL_PUMP'] == 'warm') device.setWarm(true);
  try {
    await for (final request in listener) {
      await device.handle(request);
    }
  } finally {
    await device.closePeer();
  }
}

Map<String, dynamic> _fixture(String kind, int revision) {
  if (revision != 1 && revision != 2) {
    throw ArgumentError('revision must be 1 or 2');
  }
  final color = revision == 1 ? '#E83232' : '#22D798';
  final elements = switch (kind) {
    'widget' => [
      {
        'id': 'marker',
        'type': 'shape',
        'x': '12%',
        'y': '16%',
        'w': '70%',
        'h': '55%',
        'fill': color,
      },
      {
        'id': 'label',
        'type': 'text',
        'x': '16%',
        'y': '23%',
        'w': '60%',
        'h': 62,
        'text': 'Widget · revision {{revision}}',
        'size': 28,
      },
    ],
    'web' => [
      {
        'id': 'page',
        'type': 'web',
        'x': '12%',
        'y': '16%',
        'w': '70%',
        'h': '55%',
        'html':
            '<html><head></head><body style="background:$color;color:white;font:24px sans-serif">'
            'Web · revision $revision<script>sg.setState({revision:$revision})</script></body></html>',
      },
    ],
    'world' => [
      {
        'id': 'scene',
        'type': 'world',
        'x': 0,
        'y': 0,
        'w': '100%',
        'h': '100%',
        'cam_x': 2.4,
        'cam_y': 2.2,
        'cam_z': -4.0,
        'look_x': 0,
        'look_y': .6,
        'look_z': 0,
        'fov': 48,
        'sky': '#182436',
        'light': 2.2,
        'shadows': false,
      },
      {
        'id': 'cube',
        'type': 'box',
        'in': 'scene',
        'x': 0,
        'y': 0,
        'z': 0,
        'w': 1.6,
        'h': 1.4,
        'd': 1.3,
        'color': color,
        'glow': .28,
      },
    ],
    _ => throw ArgumentError('expected widget, web or world'),
  };
  return {
    'name': kind,
    'description': 'Virtual rendering probe',
    'design': null,
    'background': '#142235',
    'state': {'revision': revision},
    'elements': elements,
  };
}

class _Device {
  _Device() {
    canvas.onEvent = (event) {
      lastEvent = event.toJson();
      behaviors.handleEvent(event);
    };
  }

  late final behaviors = CanvasBehaviors(canvas, wake: (_) {});
  Map<String, dynamic>? lastEvent;
  int pointer = 0;

  Future<void> tap(double x, double y) async {
    final context = shot.currentContext;
    if (context == null) throw StateError('canvas is not mounted');
    final viewId = View.of(context).viewId;
    final pos = Offset(x, y);
    final id = ++pointer;
    final binding = GestureBinding.instance;
    binding.handlePointerEvent(
      PointerDownEvent(pointer: id, position: pos, viewId: viewId),
    );
    await Future<void>.delayed(const Duration(milliseconds: 75));
    binding.handlePointerEvent(
      PointerUpEvent(pointer: id, position: pos, viewId: viewId),
    );
  }

  final canvas = CanvasController();
  final shot = GlobalKey();
  Map<String, dynamic> scene = {};
  int frames = 0;
  Timer? warm;
  final created = DateTime.now();

  void setWarm(bool enabled) {
    warm?.cancel();
    warm = enabled
        ? Timer.periodic(
            const Duration(milliseconds: 50),
            (_) => WidgetsBinding.instance.scheduleWarmUpFrame(),
          )
        : null;
  }

  void apply(Map<String, dynamic> next) {
    final name = next['name'] as String;
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$').hasMatch(name)) {
      throw ArgumentError('invalid name');
    }
    final elements = (next['elements'] as List).cast<Map<String, dynamic>>();
    lastEvent = null;
    if (canvas.elements.isNotEmpty) behaviors.reset();
    canvas.clear(background: next['background'] as String?);
    final design = next['design'];
    canvas.setDesign(
      design is Map
          ? Size(
              (design['width'] as num).toDouble(),
              (design['height'] as num).toDouble(),
            )
          : null,
    );
    canvas.state.clear();
    canvas.setState(Map<String, dynamic>.from(next['state'] as Map? ?? {}));
    final errors = canvas.put(elements);
    if (errors.isNotEmpty) throw StateError(errors.join(', '));
    scene = next;
    final destination = Platform.environment['VIRTUAL_SAVE_DIR'];
    if (destination != null) {
      Directory(destination).createSync(recursive: true);
      final path = '$destination/$name.json';
      File('$path.tmp').writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(next)}\n',
      );
      File('$path.tmp').renameSync(path);
    }
  }

  Future<Map<String, dynamic>> inspect() async {
    Object? window;
    if (Platform.isMacOS) {
      try {
        window = await const MethodChannel('spirit_canvas/virtual_window')
            .invokeMethod('state');
      } on MissingPluginException {
        window = 'standard runner';
      }
    }
    final binding = WidgetsBinding.instance;
    return {
      'pid': pid,
      'name': scene['name'],
      'revision': canvas.state['revision'],
      'values': canvas.state,
      'lastEvent': lastEvent,
      'frames': frames,
      'warm': warm != null,
      'window': window,
      'lifecycle': binding.lifecycleState?.name,
      'framesEnabled': binding.framesEnabled,
      'ageMs': DateTime.now().difference(created).inMilliseconds,
      'logicalSize': [canvas.size.width, canvas.size.height],
      'mounted': shot.currentContext != null,
      'webStates': WebHost.instance.states,
    };
  }

  Future<String> screenshot() async {
    // A pointer handler can finish before Flutter paints its dirty text.
    // Without this fence a PNG may still display the preceding count.
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 2),
    );
    final current = await captureCanvasWithWeb(
      shot,
      canvas,
      pixelRatio: 1,
    ).timeout(const Duration(seconds: 8));
    if (current.png == null || current.missing.isNotEmpty) {
      throw StateError('capture unavailable: ${current.missing}');
    }
    return current.png!;
  }

  RTCPeerConnection? peer;

  Future<void> closePeer() async {
    final old = peer;
    peer = null;
    if (old != null) await old.dispose();
  }

  Future<Map<String, dynamic>> answer(Map<String, dynamic> offer) async {
    if (offer['type'] != 'offer' || offer['sdp'] is! String) {
      throw ArgumentError('expected a session description offer');
    }
    await closePeer();
    final pc = await createPeerConnection({'iceServers': []});
    peer = pc;
    final gathered = Completer<void>();
    pc.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gathered.isCompleted) {
        gathered.complete();
      }
    };
    void drop() {
      if (peer == pc) unawaited(closePeer());
    }

    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        drop();
      }
    };
    pc.onDataChannel = (ch) {
      if (ch.label != 'canvas') {
        unawaited(ch.close());
        return;
      }
      ch.onDataChannelState = (state) {
        if (state == RTCDataChannelState.RTCDataChannelClosed) drop();
      };
      // An ordered channel preserves arrival order. Await each operation so
      // an edit cannot overtake a capture already in progress.
      ch.messageStream
          .asyncMap((message) async {
            if (peer != pc) return;
            int? id;
            final response = <String, dynamic>{};
            try {
              if (message.isBinary) throw FormatException('expected JSON text');
              final rpc = jsonDecode(message.text) as Map<String, dynamic>;
              id = rpc['id'] as int;
              switch (rpc['op']) {
                case 'edit':
                  apply(
                    _fixture(rpc['kind'] as String, rpc['revision'] as int),
                  );
                case 'shot':
                  response['png'] = await screenshot();
                case 'state':
                  response['state'] = await inspect();
                default:
                  throw ArgumentError('unknown canvas operation');
              }
              response['ok'] = true;
            } catch (e) {
              response.addAll({'ok': false, 'error': e.toString()});
            }
            if (peer == pc) {
              await ch.send(
                RTCDataChannelMessage(jsonEncode({'id': id, ...response})),
              );
            }
          })
          .listen(
            (_) {},
            onError: (Object error) {
              stderr.writeln('canvas DataChannel: $error');
              drop();
            },
          );
    };
    try {
      await pc.setRemoteDescription(
        RTCSessionDescription(offer['sdp'] as String, 'offer'),
      );
      await pc.setLocalDescription(await pc.createAnswer());
      await gathered.future.timeout(const Duration(seconds: 10));
      final local = await pc.getLocalDescription();
      if (local?.sdp == null) throw StateError('missing gathered answer');
      return {'type': local!.type, 'sdp': local.sdp};
    } catch (_) {
      if (peer == pc) await closePeer();
      rethrow;
    }
  }

  Future<void> handle(HttpRequest request) async {
    try {
      final res = request.response;
      res.headers.contentType = ContentType.json;
      if (request.method == 'GET' && request.uri.path == '/state') {
        res.write(jsonEncode(await inspect()));
      } else if (request.method == 'GET' && request.uri.path == '/scene') {
        res.write(jsonEncode(scene));
      } else if (request.method == 'GET' && request.uri.path == '/shot') {
        final png = await screenshot();
        res.headers.contentType = ContentType('image', 'png');
        res.add(base64Decode(png));
      } else if (request.method == 'POST') {
        final data = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        switch (request.uri.path) {
          case '/rtc-offer':
            res.write(jsonEncode(await answer(data)));
            return;
          case '/edit':
            apply(_fixture(data['kind'] as String, data['revision'] as int));
          case '/scene':
            apply(data);
          case '/open':
            final url = Uri.parse(data['url'] as String);
            if (url.scheme != 'http' || url.host != '127.0.0.1') {
              throw ArgumentError('expected a numeric loopback HTTP scene URL');
            }
            final client = HttpClient();
            try {
              final get = await client.getUrl(url);
              get.followRedirects = false;
              final response = await get.close();
              if (response.statusCode != 200) {
                throw StateError('scene returned ${response.statusCode}');
              }
              apply(
                jsonDecode(await utf8.decoder.bind(response).join())
                    as Map<String, dynamic>,
              );
            } finally {
              client.close(force: true);
            }
          case '/tap':
            await tap(
              (data['x'] as num).toDouble(),
              (data['y'] as num).toDouble(),
            );
          case '/pump':
            setWarm(data['warm'] == true);
          default:
            throw StateError('unknown operation');
        }
        res.write(jsonEncode(await inspect()));
      } else {
        res.statusCode = 404;
      }
    } catch (error) {
      request.response.statusCode = 409;
      request.response.write(jsonEncode({'error': error.toString()}));
    } finally {
      await request.response.close();
    }
  }
}
