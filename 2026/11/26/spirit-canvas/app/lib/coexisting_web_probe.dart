import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'canvas/canvas_model.dart';
import 'canvas/canvas_view.dart';
import 'canvas/web_host.dart';

/// macOS probe: run once per card type (COEXIST_WEB_CARD=0 or 1), with a
/// fresh process and a writable COEXIST_WEB_OUTPUT directory. No model or
/// system input. Web pages have distinct element IDs in the lab registry.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await WebHost.instance.start();
  runApp(const MaterialApp(home: _Probe()));
}

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with SingleTickerProviderStateMixin {
  final base = CanvasController(), card = CanvasController();
  final baseKey = GlobalKey(), cardKey = GlobalKey(), cardView = GlobalKey();
  final withWeb = Platform.environment['COEXIST_WEB_CARD'] == '1';
  // When set, test an intact card behind an opaque, moving canvas.
  final hiddenFront = Platform.environment['COEXIST_HIDDEN_FRONT'];
  bool covered = false;
  final output = Directory(Platform.environment['COEXIST_WEB_OUTPUT']!);
  final timings = <FrameTiming>[];
  final report = <String, Object?>{};
  bool showCard = false, expanded = false;
  int messages = 1, count = 0;
  late final Ticker redraw;
  final web = WebHost.instance;

  @override
  void initState() {
    super.initState();
    if (hiddenFront == null) {
      base.put([_page('background-web', 'background', '#1565c0'), _label()]);
    } else {
      base.background = '#1565c0';
      base.put([
        if (hiddenFront == 'web')
          {
            ..._page('background-web', 'background', '#1565c0'),
            'x': 0,
            'y': 0,
            'w': 2000,
            'h': 2000,
          },
        if (hiddenFront == 'flutter')
          {
            'id': 'puck',
            'type': 'text',
            'text': '●',
            'color': '#ffffff',
            'x': 24,
            'y': 150,
            'w': 52,
            'h': 48,
          },
        _label(),
      ]);
      if (hiddenFront == 'flutter') {
        base.animate(
          'puck',
          keyframes: [
            {'x': 24},
            {'x': 390},
          ],
          durationMs: 1250,
          alternate: true,
          repeat: -1,
        );
      }
    }
    card.put([if (withWeb) _page('card-web', 'history', '#7b1fa2'), _label()]);
    SchedulerBinding.instance.addTimingsCallback(_timings);
    // Keep the same small backdrop moving throughout both separate runs.
    redraw = createTicker((_) => base.setState({'frame': ++count}))..start();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  Map<String, dynamic> _label() => {
    'id': 'counter',
    'type': 'text',
    'text': 'frame {{frame}}',
    'x': 1,
    'y': 105,
    'w': 160,
    'h': 37,
  };

  Map<String, dynamic> _page(String id, String tag, String color) => {
    'id': id,
    'type': 'web',
    'x': 3,
    'y': 2,
    'w': 160,
    'h': 93,
    'html':
        '<html><head></head><body style="background:$color;color:white">'
        '<output></output><script>'
        'window.owner="$tag";window.token=crypto.randomUUID();window.n=0;'
        'window.bump=function(d){n+=d;document.querySelector("output").textContent=owner+" "+n+" "+token.slice(0,8);'
        'sg.setState({owner:owner,token:token,n:n});return n;};bump(0);'
        '</script></body></html>',
  };

  void _timings(List<FrameTiming> batch) => timings.addAll(batch);

  Future<Map> _state(String id) async {
    for (var i = 0; i < 100; i++) {
      final state = web.states[id];
      if (state is Map && state['token'] != null) return Map.of(state);
      await Future<void>.delayed(const Duration(milliseconds: 75));
    }
    throw StateError('page $id did not signal ready');
  }

  Future<void> _bump(String id, int by) async {
    final before = await _state(id);
    final expected = (before['n'] as int) + by;
    final actual = await web.eval(id, 'bump($by)');
    if (actual != '$expected') {
      throw StateError('unexpected $id result $actual');
    }
    for (var i = 0; i < 100 && web.states[id] is Map; i++) {
      if ((web.states[id] as Map)['n'] == expected) return;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    throw StateError('state update did not arrive for $id');
  }

  Map _describe(String id) => {
    'state': web.states[id],
    'nativeId': web.pages[id]?.nativeId,
  };

  Future<Map> _sample() async {
    await Future<void>.delayed(const Duration(seconds: 1));
    final rssBefore = ProcessInfo.currentRss;
    final start = count;
    final clock = Stopwatch()..start();
    timings.clear();
    await Future<void>.delayed(const Duration(seconds: 3));
    final batch = List.of(timings);
    List<double> stats(Iterable<int> values) {
      final a = values.toList()..sort();
      return a.isEmpty
          ? []
          : [
              for (final fraction in [.5, .95])
                a[((a.length - 1) * fraction).round()] / 1000,
            ];
    }

    return {
      'elapsedMs': clock.elapsedMilliseconds,
      'tickerFrames': count - start,
      'reportedFrames': batch.length,
      'buildMsP50P95': stats(batch.map((t) => t.buildDuration.inMicroseconds)),
      'rasterMsP50P95': stats(
        batch.map((t) => t.rasterDuration.inMicroseconds),
      ),
      'appRssBeforeBytes': rssBefore,
      'appRssAfterBytes': ProcessInfo.currentRss,
    };
  }

  Future<void> _still(String id, Map old) async {
    final current = await _state(id);
    if (old['token'] != current['token']) {
      throw StateError('$id page was recreated');
    }
  }

  Future<void> _capture(
    String name,
    GlobalKey key,
    CanvasController controller,
  ) async {
    final result = await captureCanvasWithWeb(key, controller);
    if (result.png == null || result.missing.isNotEmpty) {
      throw StateError('capture $name missed ${result.missing}');
    }
    await File('${output.path}/$name.png')
        .writeAsBytes(base64Decode(result.png!));
  }

  /// The driver captures only this app's window, from the same macOS user
  /// session that launched it. Avoid asking the probe itself for permission.
  Future<void> _windowPicture(String name) async {
    if (Platform.environment['COEXIST_CAPTURE_REQUESTS'] != '1') return;
    final dir = output.path;
    await File('$dir/$name.ready').writeAsString('$pid');
    final picture = File('$dir/$name-window.png');
    for (var i = 0; i < 200; i++) {
      if (await picture.exists()) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException('driver did not capture $name');
  }

  Future<void> _recordMode(
    String name,
    int baseCount,
    int cardCount,
    Map firstBase,
    Map? firstCard,
    Object? baseNative,
    Object? cardNative,
  ) async {
    await _still('background-web', firstBase);
    if (web.pages['background-web']?.nativeId != baseNative ||
        (await _state('background-web'))['n'] != baseCount) {
      throw StateError('$name background identity or value changed');
    }
    if (withWeb) {
      await _still('card-web', firstCard!);
      if (web.pages['card-web']?.nativeId != cardNative ||
          (await _state('card-web'))['n'] != cardCount) {
        throw StateError('$name card identity or value changed');
      }
    }
    await _capture('$name-base', baseKey, base);
    await _capture('$name-card', cardKey, card);
    await _windowPicture(name);
    final box = cardKey.currentContext!.findRenderObject() as RenderBox;
    final origin = box.localToGlobal(Offset.zero);
    report[name] = {
      'background': _describe('background-web'),
      'card': withWeb ? _describe('card-web') : Map.of(card.state),
      'cardX': origin.dx,
      'cardY': origin.dy,
      'cardW': box.size.width,
      'cardH': box.size.height,
      'uiState': identityHashCode(cardView.currentState),
      if (name != 'compact-return') 'perf': await _sample(),
    };
  }

  Future<void> _hiddenRun() async {
    if (!withWeb || !{'flutter', 'web'}.contains(hiddenFront)) {
      throw StateError(
        'set COEXIST_WEB_CARD=1 and COEXIST_HIDDEN_FRONT=flutter or web',
      );
    }
    if (hiddenFront == 'web') await _state('background-web');
    setState(() => showCard = true);
    final first = await _state('card-web');
    final nativeId = web.pages['card-web']!.nativeId;
    final initialView = cardView.currentState;
    await _bump('card-web', 1);
    report['foreground'] = hiddenFront;
    for (final mode in ['visible', 'closed', 'reopened']) {
      setState(() => covered = mode == 'closed');
      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (covered) {
        final result = await web.eval(
          'card-web',
          "document.body.style.backgroundColor='#00ec36';bump(1)",
        );
        if (result != '2') {
          throw StateError('editing covered WKWebView: $result');
        }
        // Give WebKit a paint opportunity before requesting a new snapshot.
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      await _capture('$mode-card', cardKey, card);
      await _windowPicture(mode);
      await _still('card-web', first);
      final page = web.pages['card-web'];
      final expected = mode == 'visible' ? 1 : 2;
      if (page?.nativeId != nativeId ||
          !identical(initialView, cardView.currentState) ||
          (await _state('card-web'))['n'] != expected) {
        throw StateError('$mode card identity or value changed');
      }
      report[mode] = {
        ..._describe('card-web'),
        'uiState': identityHashCode(cardView.currentState),
        'frame': count,
        'domColor': await web.eval(
          'card-web',
          'getComputedStyle(document.body).backgroundColor',
        ),
      };
    }
  }

  Future<void> _run() async {
    try {
      await output.create(recursive: true);
      report['card'] = withWeb ? 'web' : 'text';
      if (hiddenFront != null) {
        await _hiddenRun();
        report['pass'] = true;
        return;
      }
      final first = await _state('background-web');
      final baseNative = web.pages['background-web']!.nativeId;
      await _bump('background-web', 10);
      report['baseOnly'] = await _sample();
      setState(() {
        showCard = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final cardFirst = withWeb ? await _state('card-web') : null;
      final cardNative = web.pages['card-web']?.nativeId;
      if (withWeb && baseNative == cardNative) {
        throw StateError('web views share a native id');
      }
      if (withWeb) await _bump('card-web', 4);
      card.setState({'frame': 77});
      await _recordMode(
        'compact',
        10,
        4,
        first,
        cardFirst,
        baseNative,
        cardNative,
      );
      final originalView = cardView.currentState;
      setState(() {
        expanded = true;
        messages++;
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _bump('background-web', 1);
      if (withWeb) await _bump('card-web', 2);
      await _recordMode(
        'expanded',
        11,
        6,
        first,
        cardFirst,
        baseNative,
        cardNative,
      );
      setState(() {
        expanded = false;
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _bump('background-web', 5);
      if (withWeb) await _bump('card-web', 1);
      await _recordMode(
        'compact-return',
        16,
        7,
        first,
        cardFirst,
        baseNative,
        cardNative,
      );
      if (!identical(originalView, cardView.currentState)) {
        throw StateError('card CanvasView recreated');
      }
      setState(() {
        showCard = false;
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _still('background-web', first);
      await _bump('background-web', 1);
      report['removedCard'] = _describe('background-web');
      report['registeredPagesAfterRemoval'] = web.pages.keys.toList();
      if (web.pages.containsKey('card-web') || card.state['frame'] != 77) {
        throw StateError('card teardown or controller state unexpected');
      }
      report['pass'] = true;
    } catch (e, s) {
      report['pass'] = false;
      report['error'] = '$e\n$s';
    } finally {
      await File('${output.path}/result.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      exit(report['pass'] == true ? 0 : 1);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, size) => Stack(
        children: _layerOrder([
          Positioned.fill(
            key: const ValueKey('background'),
            child: CanvasView(controller: base, boundaryKey: baseKey),
          ),
          if (showCard)
            Positioned(
              key: const ValueKey('history'),
              right: 0,
              bottom: 0,
              width: expanded ? size.maxWidth * .64 : size.maxWidth * .45,
              height: expanded ? size.maxHeight : 220,
              child: Material(
                color: const Color(0xFFB0BEC5),
                child: Column(
                  children: [
                    Text(expanded ? 'Conversation history' : 'Message box'),
                    const Spacer(),
                    if (expanded)
                      for (var i = 0; i < messages; i++)
                        Text('Earlier message ${i + 1}'),
                    const Text('Spirit: Here is your card'),
                    SizedBox(
                      height: 142,
                      child: CanvasView(
                        key: cardView,
                        controller: card,
                        boundaryKey: cardKey,
                      ),
                    ),
                    const SizedBox(height: 32, child: Text('Write a message')),
                  ],
                ),
              ),
            ),
        ]),
      ),
    ),
  );

  List<Widget> _layerOrder(List<Widget> layers) =>
      covered ? layers.reversed.toList() : layers;

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_timings);
    redraw.dispose();
    base.dispose();
    card.dispose();
    super.dispose();
  }
}
