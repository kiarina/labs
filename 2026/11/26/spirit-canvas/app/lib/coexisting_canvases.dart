import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'canvas/canvas_model.dart';
import 'canvas/canvas_view.dart';
import 'media.dart';

/// Model-free companion entry point. Both surfaces use the lab's renderer.
/// The two scenes use Flutter elements only. WebHost's global routing is not
/// exercised by this entry point.
void main() {
  runApp(
    MaterialApp(
      title: 'Canvas coexistence',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const CoexistingCanvases(),
    ),
  );
}

class CoexistingCanvases extends StatefulWidget {
  const CoexistingCanvases({super.key});

  @override
  State<CoexistingCanvases> createState() => _CoexistingCanvasesState();
}

class _CoexistingCanvasesState extends State<CoexistingCanvases> {
  final base = CanvasController();
  CanvasController chat = CanvasController();
  final baseView = GlobalKey();
  GlobalKey chatView = GlobalKey();
  final baseShot = GlobalKey();
  GlobalKey chatShot = GlobalKey();
  final uiShot = GlobalKey();
  final targets = {
    for (final name in [
      'game',
      'room',
      'base',
      'messages',
      'overlay',
      'composer',
      'send',
      'history',
    ])
      name: GlobalKey(),
  };
  final composer = TextEditingController();
  final history = ScrollController();
  final messages = <({String role, String text})>[];
  Timer? clock;
  HttpServer? server;

  // In this variant the compact caption is separate from the live history.
  static const historyOnlyCard = bool.fromEnvironment('HISTORY_ONLY_CARD');
  bool get captionOnly => historyOnlyCard && mode == 'messages';

  static const red = '#E64732';
  static const green = '#26BD70';
  bool live = true;
  int tick = 0;
  int score = 0;
  int count = 0;
  int roomVisits = 0;
  String mode = 'messages';
  String baseKind = 'game';
  String baseColor = red;
  String chatLabel = 'カウント';
  String? result;
  String? endedBy;
  // Keep an earlier reader at the same distance from the start, including
  // when more messages arrive while the history is closed. Null follows
  // the latest message.
  double? overlayReadingPosition;

  @override
  void initState() {
    super.initState();
    _seedMessages();
    _buildBase();
    _buildChat();
    clock = Timer.periodic(const Duration(seconds: 1), (_) {
      base.setState({'tick': ++tick});
    });
    final port = int.tryParse(env('CONTROL_PORT')) ?? 0;
    if (port > 0) unawaited(_listen(port));
  }

  ({String role, String text}) get latestSpiritMessage => messages.lastWhere(
    (message) => message.role == 'author' || message.role == 'otherSpirit',
  );

  void _seedMessages() {
    messages
      ..clear()
      ..addAll(
        List.generate(
          30,
          (i) => (
            role: i.isEven ? 'author' : 'user',
            text:
                '${(i + 1).toString().padLeft(2, '0')}  ${i.isEven ? '次のステージを準備したよ。' : 'ここまでの記録を残そう。'}',
          ),
        ),
      )
      ..add((role: 'author', text: 'ゲームを続けながら、このカードで数えてみて。'));
  }

  void _buildBase() {
    base.clear(background: '#19283C');
    base.setState({'score': score, 'tick': tick});
    if (baseKind == 'room') {
      base.put([
        {
          'id': 'world',
          'type': 'world',
          'w': '100%',
          'h': '100%',
          'sky': '#9FBAD3',
          'cam_x': 0,
          'cam_y': 1.7,
          'cam_z': -4.2,
          'look_y': 1.0,
          'look_z': 0.7,
        },
        {
          'id': 'floor',
          'type': 'plane',
          'in': 'world',
          'w': 8,
          'd': 8,
          'z': 1,
          'color': '#C49A6C',
        },
        {
          'id': 'wall',
          'type': 'box',
          'in': 'world',
          'w': 8,
          'h': 3,
          'd': 0.12,
          'z': 3,
          'color': '#DDD5C7',
        },
        {
          'id': 'seat',
          'type': 'box',
          'in': 'world',
          'x': -0.65,
          'w': 1.4,
          'h': 0.5,
          'd': 0.8,
          'color': '#34665F',
        },
        {
          'id': 'orb',
          'type': 'sphere',
          'in': 'world',
          'x': 0.85,
          'z': 0.2,
          'w': 0.9,
          'h': 0.9,
          'd': 0.9,
          'color': baseColor,
        },
      ]);
    } else {
      base.put([
        {
          'id': 'field',
          'type': 'shape',
          'fill': baseColor,
          'w': '100%',
          'h': '100%',
        },
        {
          'id': 'lane',
          'type': 'shape',
          'y': '46%',
          'w': '100%',
          'h': '1%',
          'fill': '#FFFFFF88',
        },
        {
          'id': 'ball',
          'type': 'shape',
          'shape': 'ellipse',
          'x': '20%',
          'y': '38%',
          'w': 30,
          'h': 30,
          'fill': '#FFE69B',
        },
        {
          'id': 'heading',
          'type': 'text',
          'x': 16,
          'y': '19%',
          'w': '90%',
          'h': 44,
          'size': 28,
          'weight': 'bold',
          'text': 'リズムゲーム',
        },
      ]);
      base.animate(
        'ball',
        keyframes: [
          {'at': 0, 'x': 30},
          {'at': 1, 'x': 250},
        ],
        durationMs: 1800,
        repeat: -1,
        alternate: true,
      );
    }
    base.put([
      {
        'id': 'meter',
        'type': 'text',
        'x': 16,
        'y': '29%',
        'w': '90%',
        'h': 32,
        'size': 18,
        'text': 'スコア {{score}}    経過 {{tick}} 秒',
      },
      {
        'id': 'hit',
        'type': 'button',
        'x': 16,
        'y': '49%',
        'w': 100,
        'h': 44,
        'size': 16,
        'label': baseKind == 'game' ? '得点 +1' : '部屋 +1',
        'color': '#18293D',
      },
    ]);
    base.onEvent = (e) {
      if (e.kind == 'press' && e.id == 'hit' && mode != 'overlay') {
        base.setState({'score': ++score});
      }
    };
  }

  void _buildChat() {
    chat.clear(background: '#243C55');
    chat.setState({'count': count});
    chat.put([
      {
        'id': 'title',
        'type': 'text',
        'x': 12,
        'y': 5,
        'w': '94%',
        'h': 30,
        'size': 18,
        'weight': 'bold',
        'text': '観察カード　{{count}} 回',
      },
      {
        'id': 'count',
        'type': 'button',
        'x': 12,
        'y': 39,
        'w': 134,
        'h': 37,
        'size': 15,
        'label': chatLabel,
        'color': '#477B79',
      },
      {
        'id': 'note',
        'type': 'input',
        'x': 12,
        'y': 83,
        'w': '90%',
        'h': 46,
        'size': 14,
        'placeholder': 'カードのメモ',
        'submit_label': '記録',
      },
    ]);
    chat.onEvent = (e) {
      if (!live) return;
      if (e.kind == 'press' && e.id == 'count') {
        chat.setState({'count': ++count});
      }
      if (e.kind == 'submit' && e.id == 'note') {
        chat.inputValues['note'] = '${e.value}';
      }
    };
  }

  void _changeKind(String value) {
    if (!const {'game', 'room'}.contains(value)) {
      throw ArgumentError.value(value);
    }
    if (baseKind == value) return;
    setState(() {
      baseKind = value;
      if (value == 'room') roomVisits++;
      _buildBase();
    });
  }

  void _changeMode(String value) {
    if (!const {'messages', 'overlay', 'base'}.contains(value)) {
      throw ArgumentError.value(value);
    }
    if (value == mode) return;
    if (mode == 'overlay' && history.hasClients) {
      overlayReadingPosition = history.offset > 2
          ? history.position.maxScrollExtent - history.offset
          : null;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => mode = value);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || mode != value || !history.hasClients) return;
      final target = value == 'overlay' && overlayReadingPosition != null
          ? history.position.maxScrollExtent - overlayReadingPosition!
          : 0.0;
      history.jumpTo(target.clamp(0.0, history.position.maxScrollExtent));
    });
  }

  void _end(String reason) {
    if (!live) return;
    endedBy = reason;
    final note = chat.inputValues['note'] ?? '';
    result = '結果　$count 回${note.isEmpty ? '' : '　$note'}';
    messages.add((role: 'result', text: result!));
    live = false;
  }

  void _post(String role, String text) {
    if (text.trim().isEmpty) return;
    if (!const {'user', 'author', 'otherSpirit', 'other'}.contains(role)) {
      throw ArgumentError.value(role);
    }
    final readingEarlier =
        mode == 'overlay' && history.hasClients && history.offset > 2;
    final previousExtent = history.hasClients
        ? history.position.maxScrollExtent
        : 0.0;
    final previousOffset = history.hasClients ? history.offset : 0.0;
    setState(() {
      if (role != 'author') _end('message');
      messages.add((role: role, text: text));
      if (role == 'user') composer.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !history.hasClients) return;
      final max = history.position.maxScrollExtent;
      history.jumpTo(
        readingEarlier
            ? (previousOffset + max - previousExtent).clamp(0.0, max)
            : 0.0,
      );
    });
  }

  void _newChat() {
    final old = chat;
    chat = CanvasController();
    chatView = GlobalKey();
    chatShot = GlobalKey();
    live = true;
    count = 0;
    chatLabel = 'カウント';
    result = null;
    endedBy = null;
    _buildChat();
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  Widget _tab(String name, String label, bool selected, VoidCallback click) {
    return TextButton(
      key: targets[name],
      onPressed: click,
      style: TextButton.styleFrom(
        minimumSize: const Size(36, 36),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        foregroundColor: selected ? Colors.white : Colors.white60,
        backgroundColor: selected
            ? const Color(0xFF344D61)
            : Colors.transparent,
      ),
      child: Text(label, style: const TextStyle(fontSize: 13)),
    );
  }

  Widget _composer() => Row(
    children: [
      Expanded(
        child: TextField(
          key: targets['composer'],
          controller: composer,
          onSubmitted: (s) => _post('user', s),
          decoration: const InputDecoration(
            hintText: 'メッセージを書く',
            isDense: true,
            contentPadding: EdgeInsets.all(10),
          ),
        ),
      ),
      IconButton(
        key: targets['send'],
        tooltip: '送信',
        onPressed: () => _post('user', composer.text),
        icon: const Icon(Icons.send, size: 18),
      ),
    ],
  );

  Widget _compactCaption() => Align(
    alignment: Alignment.bottomRight,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 350),
      child: Material(
        color: const Color(0xFF172734),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('Spirit　${latestSpiritMessage.text}'),
            ),
            _composer(),
          ],
        ),
      ),
    ),
  );

  Widget _historyPanel() {
    final expanded = mode == 'overlay' || historyOnlyCard;
    final displayedMessages = expanded ? messages : [latestSpiritMessage];
    return LayoutBuilder(
      builder: (context, size) {
        final panelWidth = expanded
            ? math.min(520.0, size.maxWidth)
            : math.min(350.0, size.maxWidth * .75);
        final panelHeight = expanded
            ? size.maxHeight
            : math.min(live ? 242.0 : 112.0, size.maxHeight * .80);
        return Stack(
          children: [
            if (expanded)
              const Positioned.fill(
                child: ModalBarrier(
                  dismissible: false,
                  color: Color(0x400A1823),
                ),
              ),
            Positioned(
              right: 0,
              bottom: 0,
              width: panelWidth,
              height: panelHeight,
              child: Material(
                color: expanded
                    ? const Color(0xBC13202D)
                    : const Color(0xFF172734),
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        key: targets['history'],
                        reverse: true,
                        controller: history,
                        physics: expanded
                            ? const ClampingScrollPhysics()
                            : const NeverScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final m in displayedMessages)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 5),
                                child: Text(
                                  "${switch (m.role) {
                                    'user' => 'あなた',
                                    'result' => 'カード',
                                    'other' => '参加者',
                                    'otherSpirit' => '別の Spirit',
                                    _ => 'Spirit',
                                  }}　${m.text}",
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: m.role == 'result'
                                        ? Colors.amberAccent
                                        : Colors.white,
                                  ),
                                ),
                              ),
                            if (live)
                              SizedBox(
                                height: 136,
                                child: CanvasView(
                                  key: chatView,
                                  controller: chat,
                                  boundaryKey: chatShot,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (!captionOnly) _composer(),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseWidget = ExcludeFocus(
      key: const ValueKey('base layer'),
      excluding: mode == 'overlay',
      child: IgnorePointer(
        ignoring: mode == 'overlay',
        child: CanvasView(
          key: baseView,
          controller: base,
          boundaryKey: baseShot,
        ),
      ),
    );
    final historyBehindBase = mode == 'base' || captionOnly;
    final chatWidget = ExcludeSemantics(
      key: const ValueKey('chat layer'),
      excluding: historyBehindBase,
      child: ExcludeFocus(
        excluding: historyBehindBase,
        child: IgnorePointer(
          ignoring: historyBehindBase,
          child: _historyPanel(),
        ),
      ),
    );
    return RepaintBoundary(
      key: uiShot,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  _tab(
                    'game',
                    'ゲーム',
                    baseKind == 'game',
                    () => _changeKind('game'),
                  ),
                  _tab(
                    'room',
                    '部屋',
                    baseKind == 'room',
                    () => _changeKind('room'),
                  ),
                  _tab('base', '背景', mode == 'base', () => _changeMode('base')),
                  _tab(
                    'messages',
                    'メッセージ',
                    mode == 'messages',
                    () => _changeMode('messages'),
                  ),
                  _tab(
                    'overlay',
                    '重ねる',
                    mode == 'overlay',
                    () => _changeMode('overlay'),
                  ),
                ],
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: historyBehindBase
                      ? [
                          chatWidget,
                          baseWidget,
                          if (captionOnly) _compactCaption(),
                        ]
                      : [baseWidget, chatWidget],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Map<String, double>? _point(GlobalKey key, [Offset? local]) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final p = box.localToGlobal(local ?? box.size.center(Offset.zero));
    return {'x': p.dx, 'y': p.dy};
  }

  Map<String, double>? _canvasPoint(
    GlobalKey key,
    CanvasController controller,
    String id, {
    double xFraction = .5,
  }) {
    final e = controller.elements[id];
    if (e == null) return null;
    final v = controller.currentValues(e);
    return _point(
      key,
      Offset(v['x']! + v['w']! * xFraction, v['y']! + v['h']! * .5),
    );
  }

  Map<String, Object?> _state() {
    final size = MediaQuery.sizeOf(context);
    return {
      'mode': mode,
      'baseKind': baseKind,
      'tick': tick,
      'score': score,
      'count': count,
      'chatInput': chat.inputValues['note'] ?? '',
      'draft': composer.text,
      'live': live,
      'result': result,
      'endedBy': endedBy,
      'chatLabel': chatLabel,
      'baseColor': baseColor,
      'roomVisits': roomVisits,
      'messages': messages.length,
      'historyOnlyCard': historyOnlyCard,
      'visibleMessageCount': mode == 'overlay'
          ? messages.length
          : mode == 'messages'
          ? 1
          : 0,
      'latestSpiritMessage': latestSpiritMessage.text,
      'scroll': history.hasClients
          ? history.position.maxScrollExtent - history.offset
          : null,
      'maxScroll': history.hasClients ? history.position.maxScrollExtent : null,
      'baseState': identityHashCode(baseView.currentState),
      'chatState': live ? identityHashCode(chatView.currentState) : null,
      'chatController': identityHashCode(chat),
      'baseController': identityHashCode(base),
      'size': {'width': size.width, 'height': size.height},
      'points': {
        for (final t in targets.entries) t.key: _point(t.value),
        'baseButton': _canvasPoint(baseShot, base, 'hit'),
        'chatButton': live ? _canvasPoint(chatShot, chat, 'count') : null,
        'chatInput': live
            ? _canvasPoint(chatShot, chat, 'note', xFraction: .22)
            : null,
      },
    };
  }

  void _action(Map<String, dynamic> a) {
    final value = a['value'];
    switch (a['action']) {
      case 'mode':
        _changeMode(value as String);
      case 'baseKind':
        _changeKind(value as String);
      case 'editBase':
        final color = (a['color'] ?? green) as String;
        if (parseColor(color) == null) throw ArgumentError.value(color);
        baseColor = color;
        base.update(baseKind == 'game' ? 'field' : 'orb', {
          baseKind == 'game' ? 'fill' : 'color': color,
        });
      case 'editChat':
        if (!live) throw StateError('card has ended');
        final color = a['color'] as String?;
        if (color != null && parseColor(color) == null) {
          throw ArgumentError.value(color);
        }
        chatLabel = (a['label'] ?? 'もう一度数える') as String;
        chat.update('count', {'label': chatLabel, 'color': ?color});
      case 'post':
        _post(a['role'] as String, a['text'] as String);
      case 'end':
        setState(() => _end('explicit'));
      case 'newChat':
        if (!live) setState(_newChat);
      case 'scroll':
        final max = history.position.maxScrollExtent;
        final topOffset = switch (value) {
          'top' => 0.0,
          'bottom' => max,
          num n => n.toDouble().clamp(0.0, max),
          _ => throw ArgumentError.value(value),
        };
        history.jumpTo(max - topOffset);
      case 'draft':
        composer.text = a['text'] as String;
      case 'reset':
        setState(() {
          mode = 'messages';
          baseKind = 'game';
          tick = 0;
          score = 0;
          roomVisits = 0;
          baseColor = red;
          overlayReadingPosition = null;
          composer.clear();
          _seedMessages();
          _buildBase();
          _newChat();
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && history.hasClients) history.jumpTo(0);
        });
      default:
        throw ArgumentError('unknown action');
    }
  }

  Future<void> _listen(int port) async {
    final listening = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    if (!mounted) {
      await listening.close(force: true);
      return;
    }
    server = listening;
    await for (final request in listening) {
      try {
        if (request.method == 'GET' && request.uri.path == '/shot') {
          final key = switch (request.uri.queryParameters['target']) {
            'base' => baseShot,
            'chat' => chatShot,
            'ui' => uiShot,
            _ => throw ArgumentError('unknown shot target'),
          };
          final boundary = key.currentContext?.findRenderObject();
          if (boundary is! RenderRepaintBoundary) {
            throw StateError('target is not mounted');
          }
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            request.response.headers.contentType = ContentType('image', 'png');
            request.response.add(
              png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        } else {
          if (request.method == 'POST' && request.uri.path == '/action') {
            _action(
              jsonDecode(await utf8.decoder.bind(request).join())
                  as Map<String, dynamic>,
            );
            await WidgetsBinding.instance.endOfFrame.timeout(
              const Duration(seconds: 1),
              onTimeout: () {},
            );
          } else if (request.method != 'GET' || request.uri.path != '/state') {
            throw ArgumentError('unknown request');
          }
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode(_state()));
        }
      } catch (e) {
        request.response.statusCode = 400;
        request.response.write(e.toString());
      } finally {
        await request.response.close();
      }
    }
  }

  @override
  void dispose() {
    clock?.cancel();
    server?.close(force: true);
    composer.dispose();
    history.dispose();
    base.dispose();
    chat.dispose();
    super.dispose();
  }
}
