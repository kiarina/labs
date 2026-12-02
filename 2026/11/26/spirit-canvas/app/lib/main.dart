import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'canvas/behaviors.dart';
import 'canvas/canvas_model.dart';
import 'canvas/canvas_view.dart';
import 'canvas/host_link.dart';
import 'canvas/scene_files.dart';
import 'canvas/scenes.dart';
import 'canvas/sound.dart';
import 'canvas/speech.dart';
import 'canvas/web_host.dart';
import 'control_server.dart';
import 'demo_scene.dart';
import 'media.dart';
import 'self_test.dart';
import 'spirit.dart';
import 'spirit_tools.dart';

/// Waits for the next frame, at most [limit]: with the window minimized or
/// hidden, Flutter draws no frames, and a plain wait never returns.
Future<void> nextFrame({Duration limit = const Duration(milliseconds: 500)}) {
  WidgetsBinding.instance.scheduleFrame();
  return WidgetsBinding.instance.endOfFrame.timeout(limit, onTimeout: () {});
}

void main() {
  runApp(const SpiritCanvasApp());
}

class SpiritCanvasApp extends StatelessWidget {
  const SpiritCanvasApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Spirit canvas',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF6C8CFF),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => HomePageState();
}

class HomePageState extends State<HomePage> {
  final canvas = CanvasController();
  final sounds = SoundBoard();
  late final SpeechPlayer speech = SpeechPlayer(canvas)
    ..onSpoken = (id, text) {
      canvas.emit(CanvasEvent('spoken', id, {'text': text}));
    }
    ..onProblem = (p) {
      behaviors.notice('<canvas_notice from="speech" problem="${_attr(p)}"/>');
    };
  late final CanvasBehaviors behaviors = CanvasBehaviors(
    canvas,
    wake: (lines) => _send(lines, role: 'event'),
    sounds: sounds,
    speech: speech,
  );
  final scenes = SceneStore(
    builtinDir: env('SCENES_DIR'),
    savedDir: env('SAVED_SCENES_DIR'),
  );
  late final sceneFiles = SceneFiles(scenes);
  final canvasKey = GlobalKey();
  final canvasFrontKey = GlobalKey();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late final Spirit spirit;

  /// `chat` or `canvas`.
  String mode = env('START_MODE', 'canvas');

  /// The canvas the spirit put in the chat (`chat_canvas`), while it is
  /// live: shown under the history until someone writes, then it ends and
  /// leaves a card (its title, what the user did, its last picture).
  ChatCanvas? chatCanvas;
  final _canvasHost = GlobalKey();

  /// The spirit's latest words, shown over the canvas while they stream in
  /// and for a while after ([_captionHold]); a touch on the canvas hides them.
  ChatEntry? caption;
  bool captionShown = false;
  Timer? _captionTimer;

  void _showCaption(ChatEntry e) {
    _captionTimer?.cancel();
    setState(() {
      caption = e;
      captionShown = true;
    });
    if (e.done) {
      // About 4 s plus the time to read it (Japanese: ~8 characters a second).
      final hold = Duration(
        milliseconds: 4000 + (e.text.length * 1000 / 8).round(),
      );
      _captionTimer = Timer(hold, hideCaption);
    }
  }

  void hideCaption() {
    _captionTimer?.cancel();
    if (mounted && captionShown) setState(() => captionShown = false);
  }

  final _pendingEvents = <CanvasEvent>[];
  Timer? _eventTimer;
  ControlServer? _control;

  @override
  void initState() {
    super.initState();
    spirit = Spirit(
      instructions: spiritInstructions,
      tools: spiritTools,
      onTool: runTool,
    )..onSpiritText = _showCaption;
    spirit.addListener(_spiritChanged);
    canvas.onEvent = _onCanvasEvent;
    canvas.onResize = _onResize;
    _start();
  }

  Future<void> _start() async {
    await WebHost.instance.start();
    WebHost.instance.onMessage = _onWebMessage;
    final model = env('MODEL');
    final effort = env('EFFORT');
    try {
      // NO_SPIRIT=1: the lab's scripts drive it alone (no model is woken).
      if (env('NO_SPIRIT') == '1') throw StateError('NO_SPIRIT');
      await spirit.start(
        model: model.isEmpty ? null : model,
        effort: effort.isEmpty ? null : effort,
      );
    } catch (e) {
      // No Codex here (iOS, Android): the canvas still works, driven
      // through the control port.
      setState(() => spirit.status = 'no spirit: $e');
    }
    final port = int.tryParse(env('CONTROL_PORT')) ?? 0;
    if (port > 0) _control = await ControlServer.start(port, this);
    if (env('SELF_TEST') == '1') unawaited(runSelfTest(this));
  }

  @override
  void dispose() {
    _control?.close();
    behaviors.dispose();
    speech.dispose();
    sounds.dispose();
    spirit.dispose();
    super.dispose();
  }

  void _spiritChanged() {
    if (!mounted) return;
    setState(() {});
    _toBottom();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  /// Sends lines to the spirit with the mode tag and the notices that waited
  /// for the next message.
  Future<void> _send(List<String> lines, {required String role}) {
    final text = [
      '<ui mode="$mode" canvas="${canvas.size.width.round()}x${canvas.size.height.round()}" '
          'orientation="${canvas.orientation}"${canvas.design != null ? ' design="fixed, scaled to the screen"' : ''}/>',
      ...behaviors.takeNotices(),
      ...lines,
    ].join('\n');
    return spirit.send(text, role: role, mode: mode);
  }

  Future<void> sendUser(String text, {bool dry = false}) async {
    if (text.trim().isEmpty) return;
    // Writing moves the chat on: the canvas in it ends.
    await endChatCanvas(reason: 'the user wrote');
    if (dry) {
      // For the lab's scripts: in the history, but not to the model.
      spirit.addEntry(ChatEntry('user', text, mode: mode));
      return;
    }
    await _send([text], role: 'user');
  }

  /// Puts a new, empty canvas at the bottom of the chat (ending one that was
  /// there).
  Future<ToolOutcome> postChatCanvas(Map<String, dynamic> a) async {
    if (mode != 'chat') {
      return ToolOutcome(
        'the user is in canvas mode: draw on the canvas itself',
        ok: false,
      );
    }
    await endChatCanvas(reason: 'you put a new one');
    _clearCanvas();
    setState(() {
      chatCanvas = ChatCanvas(
        title: a['title'] as String? ?? '',
        aspect: ((a['aspect'] as num?)?.toDouble() ?? 16 / 9).clamp(0.5, 3.0),
      );
    });
    _toBottom();
    // Let it take its place and size in the chat; that size change is the
    // spirit's own doing, not news to wake it with.
    await nextFrame();
    await nextFrame();
    _resizeTimer?.cancel();
    _resizeFrom = null;
    return ToolOutcome(
      'ok: a ${canvas.size.width.round()}x${canvas.size.height.round()} canvas '
      'at the bottom of the chat; build it with canvas_put. It ends when '
      'anyone writes next.',
    );
  }

  /// Ends the chat's canvas: keeps its picture and what the user did as a
  /// card in the history, clears the canvas, and tells the spirit with the
  /// next message.
  Future<void> endChatCanvas({required String reason, String? result}) async {
    final c = chatCanvas;
    if (c == null) return;
    // Scrolled away, it is not drawn and gives no picture: the chat goes to
    // the bottom anyway as the next line comes.
    _toBottom();
    await nextFrame();
    await nextFrame();
    final png = (await captureCanvasWithWeb(
      canvasKey,
      canvas,
      pixelRatio: 0.6,
      frontKey: canvasFrontKey,
    )).png;
    // The spirit's line, a line a script or `on` kept in the state, or
    // the events.
    final kept = canvas.state['result'];
    final done =
        result ??
        c.result ??
        (kept is String && kept.isNotEmpty ? kept : c.summary());
    _clearCanvas();
    setState(() => chatCanvas = null);
    spirit.addEntry(
      ChatEntry(
        'canvas',
        c.title,
        card: (title: c.title, result: done, png: png),
      ),
    );
    behaviors.notice(
      '<chat_canvas ended="${_attr(c.title)}" reason="$reason" '
      'result="${_attr(done)}"/>',
    );
  }

  void _clearCanvas() {
    sceneFiles.reset();
    unawaited(sounds.stopAll());
    speech.stop();
    behaviors.reset();
    canvas.state.clear();
    canvas.clear();
    canvas.setDesign(null);
  }

  Size? _resizeFrom;
  Timer? _resizeTimer;

  /// The canvas changed size: scripts hear at once; the spirit, once the
  /// size settles (a window being dragged fires many), now if the
  /// orientation flipped or the area changed by a quarter or more, else
  /// with the next message.
  void _onResize(Size from, Size to, {required bool byScreen}) {
    behaviors.resized(to);
    // A design the spirit set (or a scene it loaded) is its own doing.
    if (!byScreen) return;
    _resizeFrom ??= from;
    _resizeTimer?.cancel();
    _resizeTimer = Timer(const Duration(milliseconds: 700), () {
      final a = _resizeFrom!;
      final b = canvas.size;
      _resizeFrom = null;
      if (a == b) return;
      final flipped = (a.width >= a.height) != (b.width >= b.height);
      final ratio = (b.width * b.height) / math.max(1, a.width * a.height);
      final big = ratio > 1.25 || ratio < 0.75;
      final line =
          '<canvas_event event="resize" id="canvas" value="${b.width.round()}x${b.height.round()}" '
          'from="${a.width.round()}x${a.height.round()}" orientation="${canvas.orientation}"/>';
      if (canvas.elements.isEmpty) return;
      if (flipped || big) {
        _send([line], role: 'event');
      } else {
        behaviors.notice(line);
      }
    });
  }

  /// A message from a `web` element's page (`sg.emit`, `sg.setState`,
  /// errors).
  void _onWebMessage(String id, Map<String, dynamic> m) {
    switch (m['type']) {
      case 'event':
        _onCanvasEvent(
          CanvasEvent('web', id, {'name': m['name'], 'data': m['data']}),
          wake: m['wake'] as bool?,
          laterReason: 'the page asked to tell you later',
        );
      case 'error':
        behaviors.notice(
          '<canvas_notice from="web:${_attr(id)}" error="${_attr('${m['text']}')}"/>',
        );
      case 'log':
        debugPrint('[web:$id] ${m['text']}');
    }
  }

  void _onCanvasEvent(CanvasEvent e, {bool? wake, String? laterReason}) {
    hideCaption();
    if (e.kind != 'spoken') chatCanvas?.events.add(e);
    // The element's own actions and the scripts' handlers run here, at once.
    var decided = behaviors.handleEvent(e);
    // A line said to its end is news, not a call: told later unless
    // something asked otherwise.
    if (e.kind == 'spoken' && decided == 'now' && wake == null) {
      decided = 'later';
    }
    switch (wake == null ? decided : (wake ? 'now' : 'later')) {
      case 'none':
        return;
      case 'later':
        behaviors.notice(
          _eventLine(
            e,
            handled: true,
            reason: wake == false ? laterReason : null,
          ),
        );
        return;
    }
    _pendingEvents.add(e);
    // Events that come together (a choice, then a submit) go as one message.
    _eventTimer?.cancel();
    _eventTimer = Timer(const Duration(milliseconds: 250), _flushEvents);
  }

  void _flushEvents() {
    if (_pendingEvents.isEmpty) return;
    final lines = [for (final e in _pendingEvents) _eventLine(e)];
    _pendingEvents.clear();
    _send(lines, role: 'event');
  }

  String _eventLine(CanvasEvent e, {bool handled = false, String? reason}) =>
      '<canvas_event event="${e.kind}" id="${_attr(e.id)}"'
      '${e.value != null ? ' value="${_attr(e.value is String ? e.value as String : jsonEncode(e.value))}"' : ''}'
      '${handled ? ' handled="${reason ?? 'on the canvas'}" at="${e.at.toIso8601String().substring(11, 19)}"' : ''}/>';

  String _attr(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('"', '&quot;')
      .replaceAll('<', '&lt;');

  /// Runs one canvas tool for the spirit.
  Future<ToolOutcome> runTool(String name, Map<String, dynamic> a) async {
    switch (name) {
      case 'canvas_view':
        final elements = canvas.describe(
          abbreviate: env('ABBREVIATE_VIEW', '1') == '1',
        );
        final text = jsonEncode({
          'mode': mode,
          'canvas': {
            'width': canvas.size.width.round(),
            'height': canvas.size.height.round(),
            'orientation': canvas.orientation,
            if (canvas.design != null) ...{
              'design': true,
              'screen': {
                'width': canvas.screen.width.round(),
                'height': canvas.screen.height.round(),
              },
            },
            'background': canvas.background,
          },
          'elements': [
            for (final e in elements)
              if (sceneFiles.sources['element:${e['id']}'] case final src?)
                {
                  ...e,
                  'html':
                      '(from $src, ${(canvas.elements['${e['id']}']?.props['html'] as String? ?? '').length} chars; read or edit it with canvas_file)',
                }
              else
                e,
          ],
          ...behaviors.describe(),
          if (sceneFiles.sources.keys.any((k) => k.startsWith('script:')))
            'script_files': {
              for (final MapEntry(:key, :value) in sceneFiles.sources.entries)
                if (key.startsWith('script:')) key.substring(7): value,
            },
          if (WebHost.instance.pages.isNotEmpty)
            'web': {
              for (final id in WebHost.instance.pages.keys)
                id: {
                  'state': WebHost.instance.states[id],
                  // The picture does not show web views: their text instead.
                  'text': await WebHost.instance.eval(
                    id,
                    "document.body ? document.body.innerText.slice(0, 800) : ''",
                  ),
                },
            },
        });
        final images = <String>[];
        var note = '';
        if (a['image'] as bool? ?? true) {
          // Let a just-changed canvas draw first.
          await nextFrame();
          final shot = await captureCanvasWithWeb(
            canvasKey,
            canvas,
            frontKey: canvasFrontKey,
          );
          if (shot.png != null) images.add(shot.png!);
          if (shot.missing.isNotEmpty) {
            note =
                '\n(web elements whose picture is missing or old: ${jsonEncode(shot.missing)})';
          }
          // Android draws a web view's last frame: with the app in the
          // background, page changes since then are not in the picture.
          if (Platform.isAndroid &&
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed &&
              canvas.elements.values.any((e) => e.type == 'web')) {
            note += '\n(the app is in the background: web pages in the picture may be out of date; read their state and text instead)';
          }
        }
        return ToolOutcome('$text$note', images: images);
      case 'canvas_put':
        final items = [
          for (final e in (a['elements'] as List? ?? const []))
            if (e is Map) e.cast<String, dynamic>(),
        ];
        final problems = [
          if (SceneFiles.enabled) ...await sceneFiles.resolveElements(items),
          ...canvas.put(items),
        ];
        final long = SceneFiles.enabled
            ? [
                for (final e in items)
                  if (e['html'] case final String h)
                    if (SceneFiles.longLinesNote(h) case final n
                        when n.isNotEmpty)
                      '${e['id']}$n',
              ]
            : const <String>[];
        return ToolOutcome(
          '${problems.isEmpty ? 'ok: put ${items.length}' : 'put ${items.length - problems.length}; problems: ${problems.join('; ')}'}'
          '${long.isEmpty ? '' : '; ${long.join('; ')}'}',
          ok: problems.length < items.length || items.isEmpty,
        );
      case 'canvas_update':
        final props = {
          ...(a['props'] as Map? ?? const {}).cast<String, dynamic>(),
        };
        if (SceneFiles.enabled && props.containsKey('html')) {
          final one = {'id': a['id'], 'html': props['html']};
          final p = await sceneFiles.resolveElements([one]);
          if (p.isNotEmpty) return ToolOutcome(p.join('; '), ok: false);
          props['html'] = one['html'];
        }
        final err = canvas.update(
          a['id'] as String,
          props,
          transitionMs: (a['transition_ms'] as num?)?.toDouble(),
          easing: a['easing'] as String? ?? 'ease_in_out',
        );
        return ToolOutcome(err ?? 'ok', ok: err == null);
      case 'canvas_animate':
        final err = canvas.animate(
          a['id'] as String,
          keyframes: [
            for (final k in (a['keyframes'] as List? ?? const []))
              if (k is Map) k.cast<String, dynamic>(),
          ],
          durationMs: (a['duration_ms'] as num?)?.toDouble() ?? 1000,
          repeat: (a['repeat'] as num?)?.toInt() ?? 1,
          alternate: a['alternate'] as bool? ?? false,
          easing: a['easing'] as String? ?? 'ease_in_out',
        );
        return ToolOutcome(err ?? 'ok', ok: err == null);
      case 'canvas_remove':
        final missing = canvas.remove([
          for (final id in (a['ids'] as List? ?? const [])) '$id',
        ]);
        return ToolOutcome(
          missing.isEmpty ? 'ok' : 'not found: ${missing.join(', ')}',
        );
      case 'canvas_clear':
        sceneFiles.reset();
        unawaited(sounds.stopAll());
        speech.stop();
        behaviors.reset();
        canvas.state.clear();
        canvas.clear(background: a['background'] as String?);
        final design = a['design'] as Map?;
        canvas.setDesign(
          design == null
              ? null
              : Size(
                  (design['width'] as num).toDouble(),
                  (design['height'] as num).toDouble(),
                ),
        );
        return ToolOutcome(
          'ok: the canvas is ${canvas.size.width.round()}x${canvas.size.height.round()}'
          '${canvas.design != null ? ' (fixed, scaled to the screen)' : ' (the screen)'}',
        );
      case 'canvas_state':
        final set = (a['set'] as Map? ?? const {}).cast<String, dynamic>();
        for (final k in (a['delete'] as List? ?? const [])) {
          canvas.state.remove('$k');
        }
        canvas.setState(set);
        behaviors.stateChangedBySpirit();
        return ToolOutcome(jsonEncode({'state': canvas.state}));
      case 'canvas_timeline':
        final err = behaviors.defineTimeline(
          a['id'] as String,
          [
            for (final st in (a['steps'] as List? ?? const []))
              if (st is Map) st.cast<String, dynamic>(),
          ],
          repeat: (a['repeat'] as num?)?.toInt() ?? 1,
          cycleMs: (a['cycle_ms'] as num?)?.toDouble(),
          start: a['start'] as bool? ?? true,
        );
        return ToolOutcome(err ?? 'ok', ok: err == null);
      case 'canvas_timeline_stop':
        return ToolOutcome(
          behaviors.stopTimeline(a['id'] as String)
              ? 'ok'
              : 'no timeline "${a['id']}"',
        );
      case 'canvas_script':
        String code;
        try {
          code = SceneFiles.enabled
              ? await sceneFiles.resolveScript(
                  a['id'] as String,
                  a['code'] as String,
                )
              : a['code'] as String;
        } on Object catch (e) {
          return ToolOutcome('failed: $e', ok: false);
        }
        final err = behaviors.loadScript(a['id'] as String, code);
        // Let the script's first changes draw before the spirit looks.
        await nextFrame();
        return ToolOutcome(
          err == null ? 'ok: running' : 'failed: $err',
          ok: err == null,
        );
      case 'canvas_script_stop':
        return ToolOutcome(
          behaviors.stopScript(a['id'] as String)
              ? 'ok'
              : 'no script "${a['id']}"',
        );
      case 'canvas_speak':
        final problems = behaviors.runActions([
          {'do': 'speak', ...a},
        ], from: 'spirit');
        return ToolOutcome(
          problems.isEmpty ? 'ok: queued' : problems.join('; '),
          ok: problems.isEmpty,
        );
      case 'canvas_audio':
        final actions = [
          if (a['sound'] case final Map m)
            {'do': 'sound', ...m.cast<String, dynamic>()},
          if (a.containsKey('bgm'))
            {
              'do': 'bgm',
              if (a['bgm'] case final Map m) ...m.cast<String, dynamic>(),
              if ((a['bgm'] as Map?)?['stop'] == true) 'src': null,
            },
        ];
        if (actions.isEmpty) return ToolOutcome('nothing to play', ok: false);
        final problems = behaviors.runActions(actions, from: 'spirit');
        return ToolOutcome(
          problems.isEmpty ? 'ok' : problems.join('; '),
          ok: problems.isEmpty,
        );
      case 'canvas_scenes':
        return ToolOutcome(jsonEncode({'scenes': scenes.list()}));
      case 'canvas_save':
        return _saveScene(a);
      case 'canvas_load':
        return _loadScene(a);
      case 'host_http':
        final r = await HostLink.instance.request(
          a['method'] as String? ?? 'GET',
          a['path'] as String? ?? '/',
          body: a['body'],
        );
        return ToolOutcome(jsonEncode(r));
      case 'canvas_file':
        return _sceneFile(a);
      case 'canvas_web_eval':
        return ToolOutcome(
          await WebHost.instance.eval(a['id'] as String, a['js'] as String),
        );
      case 'chat_canvas':
        switch (a['action'] as String? ?? 'post') {
          case 'post':
            return postChatCanvas(a);
          case 'result':
            final c = chatCanvas;
            if (c == null) {
              return ToolOutcome('no canvas in the chat', ok: false);
            }
            c.result = a['result'] as String?;
            return ToolOutcome('ok');
          case 'end':
            if (chatCanvas == null) {
              return ToolOutcome('no canvas in the chat', ok: false);
            }
            await endChatCanvas(
              reason: 'you ended it',
              result: a['result'] as String?,
            );
            return ToolOutcome('ok: ended');
        }
        return ToolOutcome('unknown action', ok: false);
      case 'canvas_media':
        return ToolOutcome(
          jsonEncode({
            ...MediaLibrary.instance.list(),
            'model_info': MediaLibrary.instance.modelInfo(),
          }),
        );
    }
    return ToolOutcome('unknown tool $name', ok: false);
  }

  ToolOutcome _saveScene(Map<String, dynamic> a) {
    final name = a['name'] as String;
    final params = <String, dynamic>{
      for (final MapEntry(:key, :value)
          in (a['params'] as Map? ?? const {}).entries)
        '$key': {
          ...(value as Map? ?? const {}).cast<String, dynamic>(),
          // A param without a default takes the value it has now.
          if (value?['default'] == null && canvas.state.containsKey(key))
            'default': canvas.state[key],
        },
    };
    final scene = {
      'name': name,
      'description': a['description'],
      'params': params,
      'background': canvas.background,
      // null: made to follow the screen's size.
      'design': switch (canvas.design) {
        final d? => {'width': d.width, 'height': d.height},
        null => null,
      },
      'elements': [for (final e in canvas.ordered) e.toJson()],
      'state': {
        for (final MapEntry(:key, :value) in canvas.state.entries)
          if (!params.containsKey(key)) key: value,
      },
      'timelines': behaviors.timelineDefs,
      'scripts': behaviors.scriptSources,
      'bgm': ?sounds.bgmState,
      'saved_at': DateTime.now().toIso8601String(),
    };
    try {
      if (SceneFiles.enabled) {
        final parts = sceneFiles.split(
          name,
          scene['elements'] as List<Map<String, dynamic>>,
          Map.of(behaviors.scriptSources),
        );
        scene['elements'] = parts.elements;
        scene['scripts'] = parts.scripts;
        final bytes = scenes.writeFolder(name, scene, parts.files);
        sceneFiles
          ..scene = name
          ..dir = scenes.savedFolder(name);
        return ToolOutcome(
          'ok: saved "$name" as a folder ($bytes bytes: scene.json'
          '${parts.files.keys.map((f) => ', $name/$f').join()}; '
          '${canvas.elements.length} elements, ${behaviors.scriptSources.length} scripts, '
          '${behaviors.timelineDefs.length} timelines)',
        );
      }
      final bytes = scenes.write(name, scene);
      return ToolOutcome(
        'ok: saved "$name" ($bytes bytes, ${canvas.elements.length} elements, '
        '${behaviors.scriptSources.length} scripts, ${behaviors.timelineDefs.length} timelines)',
      );
    } on Object catch (e) {
      return ToolOutcome('failed: $e', ok: false);
    }
  }

  /// canvas_file: read and change a saved screen's files (Part 21), and
  /// reload what on the canvas came from the file changed.
  ToolOutcome _sceneFile(Map<String, dynamic> a) {
    final action = a['action'] as String? ?? 'read';
    final path = (a['path'] as String? ?? '').trim();
    try {
      switch (action) {
        case 'list':
          final name = path.split('/').first;
          return ToolOutcome(jsonEncode({'files': sceneFiles.list(name)}));
        case 'read':
          final f = sceneFiles.file(path);
          if (!f.existsSync()) return ToolOutcome('no file $path', ok: false);
          final lines = f.readAsLinesSync();
          final from = ((a['from_line'] as num?)?.toInt() ?? 1).clamp(
            1,
            lines.length + 1,
          );
          final to = ((a['to_line'] as num?)?.toInt() ?? lines.length).clamp(
            from - 1,
            lines.length,
          );
          // Long lines (CSS on one line) are cut unless full: find shows
          // the part around what you look for.
          final full = a['full'] == true;
          String cut(String l) => full || l.length <= 300
              ? l
              : '${l.substring(0, 300)}…(+${l.length - 300} chars: use find, or full: true)';
          return ToolOutcome(
            '$path, lines $from-$to of ${lines.length}:\n'
            '${[for (var i = from; i <= to; i++) '$i\t${cut(lines[i - 1])}'].join('\n')}',
          );
        case 'find':
          // grep: the places that hold `query` (or the `regex`), each with
          // the text around it on its line, exactly as in the file, to copy
          // into edit's old.
          final f = sceneFiles.file(path);
          if (!f.existsSync()) return ToolOutcome('no file $path', ok: false);
          final q = a['query'] as String? ?? '';
          if (q.isEmpty) return ToolOutcome('query is empty', ok: false);
          final Pattern pat = a['regex'] == true ? RegExp(q) : q;
          final around = ((a['around'] as num?)?.toInt() ?? 80).clamp(0, 400);
          final max = ((a['max'] as num?)?.toInt() ?? 20).clamp(1, 100);
          final lines = f.readAsLinesSync();
          final hits = <String>[];
          var total = 0;
          for (var i = 0; i < lines.length; i++) {
            final l = lines[i];
            for (final m in pat.allMatches(l)) {
              total++;
              if (hits.length >= max) continue;
              final s0 = (m.start - around).clamp(0, l.length);
              final e0 = (m.end + around).clamp(0, l.length);
              hits.add(
                'line ${i + 1}, col ${m.start + 1}: '
                '${s0 > 0 ? '…' : ''}${l.substring(s0, e0)}${e0 < l.length ? '…' : ''}',
              );
            }
          }
          return ToolOutcome(
            total == 0
                ? 'not found in $path'
                : '$total in $path${total > hits.length ? ' (first ${hits.length})' : ''}:\n${hits.join('\n')}',
          );
        case 'write':
        case 'edit':
          final f = sceneFiles.file(path, write: true);
          String text;
          var count = 1;
          var edits = 1;
          if (action == 'write') {
            text = a['text'] as String? ?? '';
          } else {
            if (!f.existsSync()) return ToolOutcome('no file $path', ok: false);
            // One replacement (old/new) or several at once (edits), applied
            // in order; if any fails nothing is written.
            final list = a['edits'] is List
                ? [
                    for (final e in a['edits'] as List)
                      if (e is Map) e.cast<String, dynamic>(),
                  ]
                : [
                    {'old': a['old'], 'new': a['new'], 'all': a['all']},
                  ];
            if (list.isEmpty) return ToolOutcome('no edits', ok: false);
            edits = list.length;
            text = f.readAsStringSync();
            count = 0;
            for (final (i, e) in list.indexed) {
              final which = list.length > 1 ? 'edit ${i + 1}: ' : '';
              final old = e['old'] as String? ?? '';
              if (old.isEmpty) {
                return ToolOutcome(
                  '${which}old is empty; nothing written',
                  ok: false,
                );
              }
              final n = old.allMatches(text).length;
              if (n == 0) {
                return ToolOutcome(
                  '${which}old was not found in $path (after the edits before it): copy it exactly from find or read; nothing written',
                  ok: false,
                );
              }
              if (n > 1 && e['all'] != true) {
                return ToolOutcome(
                  '${which}old is found $n times in $path: include more around it, or all: true; nothing written',
                  ok: false,
                );
              }
              text = text.replaceAll(old, e['new'] as String? ?? '');
              count += n;
            }
          }
          f.parent.createSync(recursive: true);
          f.writeAsStringSync(text);
          final reloaded = <String>[];
          for (final key in sceneFiles.usersOf(path)) {
            final id = key.substring(key.indexOf(':') + 1);
            if (key.startsWith('element:')) {
              if (canvas.update(id, {'html': text}) == null) {
                reloaded.add('page $id');
              }
            } else {
              final err = behaviors.loadScript(id, text);
              reloaded.add(
                err == null ? 'script $id' : 'script $id failed: $err',
              );
            }
          }
          return ToolOutcome(
            'ok: ${action == 'write' ? 'wrote' : 'replaced $count place${count == 1 ? '' : 's'}${edits > 1 ? ' ($edits edits)' : ''} in'} '
            '$path (${text.length} chars)'
            '${reloaded.isEmpty ? '' : '; reloaded ${reloaded.join(', ')}'}'
            '${SceneFiles.longLinesNote(text)}',
          );
      }
      return ToolOutcome('unknown action $action', ok: false);
    } on Object catch (e) {
      return ToolOutcome('failed: $e', ok: false);
    }
  }

  Future<ToolOutcome> _loadScene(Map<String, dynamic> a) async {
    final watch = Stopwatch()..start();
    final name = a['name'] as String;
    final found = scenes.find(name);
    if (found == null) return ToolOutcome('no scene "$name"', ok: false);
    final scene = found.scene;
    final values = (a['values'] as Map? ?? const {}).cast<String, dynamic>();
    final params = (scene['params'] as Map? ?? const {})
        .cast<String, dynamic>();
    final problems = <String>[
      for (final k in values.keys)
        if (!params.containsKey(k)) 'unknown param "$k"',
    ];
    behaviors.reset();
    sceneFiles.use(name, found.dir);
    // Pages and scripts kept as files are read before anything is made.
    final items = [
      for (final e in (scene['elements'] as List? ?? const []))
        if (e is Map) {...e.cast<String, dynamic>()},
    ];
    problems.addAll(await sceneFiles.resolveElements(items));
    final scripts = <String, String>{};
    for (final MapEntry(:key, :value)
        in (scene['scripts'] as Map? ?? const {})
            .cast<String, dynamic>()
            .entries) {
      try {
        scripts[key] = await sceneFiles.resolveScript(key, '$value');
      } on Object catch (e) {
        problems.add('script $key: $e');
      }
    }
    canvas.state.clear();
    canvas.clear(background: scene['background'] as String?);
    // Scenes saved before the canvas followed the screen were made at
    // 1280x800: keep them at it, scaled to fit.
    final design = scene.containsKey('design')
        ? switch (scene['design']) {
            final Map d => Size(
              (d['width'] as num).toDouble(),
              (d['height'] as num).toDouble(),
            ),
            _ => null,
          }
        : kLegacyDesign;
    canvas.setDesign(design);
    canvas.setState({
      ...(scene['state'] as Map? ?? const {}).cast<String, dynamic>(),
      for (final MapEntry(:key, :value) in params.entries)
        if ((value as Map?)?['default'] != null) key: value!['default'],
      ...values,
    });
    behaviors.stateChangedBySpirit();
    problems.addAll(canvas.put(items));
    for (final MapEntry(:key, :value)
        in (scene['timelines'] as Map? ?? const {})
            .cast<String, dynamic>()
            .entries) {
      final t = (value as Map).cast<String, dynamic>();
      final err = behaviors.defineTimeline(
        key,
        [
          for (final st in (t['steps'] as List? ?? const []))
            if (st is Map) st.cast<String, dynamic>(),
        ],
        repeat: (t['repeat'] as num?)?.toInt() ?? 1,
        cycleMs: (t['cycle_ms'] as num?)?.toDouble(),
        start: t['start'] as bool? ?? true,
      );
      if (err != null) problems.add('timeline $key: $err');
    }
    for (final MapEntry(:key, :value) in scripts.entries) {
      final err = behaviors.loadScript(key, value);
      if (err != null) problems.add('script $key: $err');
    }
    final bgm = (scene['bgm'] as Map?)?.cast<String, dynamic>();
    behaviors.runActions([
      {
        'do': 'bgm',
        'src': bgm?['src'],
        'volume': bgm?['volume'] ?? 0.5,
        'fade_ms': 800,
      },
    ], from: 'scene:$name');
    final ms = watch.elapsedMilliseconds;
    await nextFrame();
    debugPrint('[scene] loaded $name in ${ms}ms');
    return ToolOutcome(
      'ok: loaded "$name" in ${ms}ms (${canvas.elements.length} elements)'
      '${problems.isEmpty ? '' : '; problems: ${problems.join('; ')}'}',
    );
  }

  /// Saves a PNG of the canvas (for the lab's records).
  Future<String?> saveSnapshot(String name) async {
    final dir = env(
      'LOG_DIR',
      '${Directory.systemTemp.path}/spirit-canvas-logs',
    );
    await nextFrame();
    final png = (await captureCanvasWithWeb(
      canvasKey,
      canvas,
      pixelRatio: 1,
      frontKey: canvasFrontKey,
    )).png;
    if (png == null) return null;
    final f = File('$dir/$name.png');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(base64Decode(png));
    return f.path;
  }

  void setMode(String m) => setState(() => mode = m);

  bool scrollHistory(String to) {
    if (!_scroll.hasClients) return false;
    final p = _scroll.position;
    _scroll.jumpTo(to == 'top' ? p.minScrollExtent : p.maxScrollExtent);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _topBar(),
            Expanded(
              child: Stack(
                children: [
                  // The canvas stays mounted (and drawn) in chat mode, so the
                  // spirit can still look at it and media keep their state;
                  // with a canvas in the chat, it moves there (same state).
                  if (mode != 'chat' || chatCanvas == null)
                    Positioned.fill(
                      child: Container(
                        color: Colors.black,
                        alignment: Alignment.center,
                        child: _canvasView(),
                      ),
                    ),
                  if (mode == 'canvas' &&
                      caption != null &&
                      caption!.text.isNotEmpty)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 12,
                      child: IgnorePointer(
                        ignoring: !captionShown,
                        child: AnimatedOpacity(
                          opacity: captionShown ? 1 : 0,
                          duration: const Duration(milliseconds: 300),
                          child: GestureDetector(
                            onTap: hideCaption,
                            child: _caption(caption!),
                          ),
                        ),
                      ),
                    ),
                  if (mode == 'chat')
                    Positioned.fill(
                      child: ColoredBox(
                        color: Theme.of(context).colorScheme.surface,
                        child: _history(),
                      ),
                    ),
                ],
              ),
            ),
            _inputBar(),
          ],
        ),
      ),
    );
  }

  Widget _canvasView() => KeyedSubtree(
    key: _canvasHost,
    // Any touch on the canvas hides the caption.
    child: Listener(
      onPointerDown: (_) => hideCaption(),
      child: CanvasView(
        controller: canvas,
        boundaryKey: canvasKey,
        frontKey: canvasFrontKey,
      ),
    ),
  );

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'chat',
                icon: Icon(Icons.chat_bubble_outline),
                label: Text('チャット'),
              ),
              ButtonSegment(
                value: 'canvas',
                icon: Icon(Icons.brush_outlined),
                label: Text('キャンバス'),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (s) => setMode(s.first),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              '${spirit.status}${spirit.model != null ? ' · ${spirit.model}' : ''}',
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: () async {
              for (final call in kDemoScene) {
                await runTool(call.$1, call.$2);
              }
            },
            child: const Text('見本'),
          ),
          if (spirit.running) ...[
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            IconButton(
              icon: const Icon(Icons.stop_circle_outlined),
              onPressed: spirit.interrupt,
            ),
          ],
        ],
      ),
    );
  }

  Widget _caption(ChatEntry e) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 760),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xCC000000),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          e.text,
          style: const TextStyle(
            fontSize: 16,
            color: Colors.white,
            height: 1.4,
          ),
        ),
      ),
    );
  }

  Widget _history() {
    final entries = spirit.entries;
    final live = chatCanvas;
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverList.builder(
            itemCount: entries.length,
            itemBuilder: (context, i) => _entry(context, entries[i]),
          ),
        ),
        // Not in the lazy list: kept mounted (and its state) while scrolled
        // away.
        if (live != null) SliverToBoxAdapter(child: _liveCanvas(context, live)),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }

  Widget _liveCanvas(BuildContext context, ChatCanvas c) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: scheme.primary, width: 1.5),
              borderRadius: BorderRadius.circular(14),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (c.title.isNotEmpty)
                    Container(
                      color: scheme.surfaceContainerHigh,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Text(
                        c.title,
                        style: TextStyle(fontSize: 12, color: scheme.primary),
                      ),
                    ),
                  AspectRatio(aspectRatio: c.aspect, child: _canvasView()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// An ended canvas: faded picture, its title and what the user did.
  Widget _endedCard(BuildContext context, ChatEntry e) {
    final scheme = Theme.of(context).colorScheme;
    final card = e.card!;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          border: Border.all(color: scheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            if (card.png != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 96,
                  height: 54,
                  child: Opacity(
                    opacity: 0.45,
                    child: ColorFiltered(
                      colorFilter: const ColorFilter.matrix([
                        0.33, 0.33, 0.33, 0, 0, //
                        0.33, 0.33, 0.33, 0, 0, //
                        0.33, 0.33, 0.33, 0, 0, //
                        0, 0, 0, 1, 0,
                      ]),
                      child: Image.memory(
                        base64Decode(card.png!),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '⏹ 終了したキャンバス${card.title.isEmpty ? '' : '・${card.title}'}',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    card.result,
                    style: const TextStyle(fontSize: 13),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entry(BuildContext context, ChatEntry e) {
    final scheme = Theme.of(context).colorScheme;
    final text = e.text.replaceFirst(RegExp(r'^<ui [^>]*/>\n'), '');
    switch (e.role) {
      case 'tool':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            '⚙ ${e.tool}  $text',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: scheme.onSurfaceVariant,
              fontFamily: 'Menlo',
            ),
          ),
        );
      case 'error':
        return Text('⚠ $text', style: TextStyle(color: scheme.error));
      case 'canvas':
        return _endedCard(context, e);
    }
    final mine = e.role == 'user' || e.role == 'event';
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: const BoxConstraints(maxWidth: 640),
        decoration: BoxDecoration(
          color: mine ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          e.role == 'event' ? '🖱 $text' : text,
          style: TextStyle(fontSize: e.role == 'event' ? 12 : 15),
        ),
      ),
    );
  }

  Widget _inputBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _input,
              minLines: 1,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: mode == 'canvas' ? 'キャンバスの spirit へ' : 'メッセージ',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                isDense: true,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: _submit, icon: const Icon(Icons.send)),
        ],
      ),
    );
  }

  void _submit() {
    final text = _input.text;
    _input.clear();
    sendUser(text);
  }
}

/// A canvas the spirit put in the chat, while it is live.
class ChatCanvas {
  ChatCanvas({required this.title, required this.aspect});

  final String title;

  /// Width / height.
  final double aspect;

  /// What the user did, as the spirit put it (`chat_canvas` result).
  String? result;

  /// What happened on it, for a result the spirit did not give.
  final events = <CanvasEvent>[];

  String summary() {
    // The last of each part (a choice, then its submit: one line).
    final last = <String, CanvasEvent>{};
    for (final e in events) {
      last.remove(e.id);
      last[e.id] = e;
    }
    final done = [
      for (final e in last.values)
        if (e.value == null || e.value == '')
          '${e.id} (${e.kind})'
        else
          '${e.id}: ${e.value is String ? e.value : jsonEncode(e.value)}',
    ];
    if (done.isEmpty) return '操作なし';
    return done.length <= 3
        ? done.join(' · ')
        : '${done.sublist(done.length - 3).join(' · ')} ほか ${done.length - 3} 件';
  }
}
