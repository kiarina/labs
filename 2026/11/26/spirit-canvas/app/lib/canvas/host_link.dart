import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../media.dart';

/// A change on the Host, pushed to the devices listening (Part 20).
class HostPush {
  HostPush(this.topic, this.value, this.seq, {this.initial = false});

  /// A `/kv` key, or `notes`.
  final String topic;
  final Object? value;

  /// The Host's change number (0 for [initial]).
  final int seq;

  /// The value at the time of listening (or of joining again), not a change.
  final bool initial;

  Map<String, Object?> toJson() => {
    'event': 'host',
    'id': topic,
    'value': value,
    'seq': seq,
    if (initial) 'initial': true,
  };
}

/// An answer from the Host.
class HostAnswer {
  HostAnswer(this.status, this.contentType, this.bytes);

  final int status;
  final String contentType;
  final Uint8List bytes;
}

/// The way to the family's own PC (the Host), and nowhere else (Parts 18
/// and 19).
///
/// Scripts (`sg.http`), pages (`host://`) and the spirit (`host_http`) all
/// go through [request] or [send], which take a path only. Two ways in:
///
/// - `HOST_RTC=<signal url>`: a WebRTC data channel to the Host's peer
///   (`host_peer.py`), as Spirits Garden reaches the Host from a phone.
///   `HOST_RTC_RELAY=1` uses TURN relays only (the way from outside home).
/// - `HOST_URL=<url>`: plain HTTP to the Host's web server (same machine).
class HostLink {
  HostLink._();

  static final instance = HostLink._();

  static const maxBody = 1 << 20;
  static const timeout = Duration(seconds: 8);

  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  late final _RtcTunnel? _rtc = switch (env('HOST_RTC')) {
    '' => null,
    final s => _RtcTunnel(
      Uri.parse(s.endsWith('/') ? s : '$s/'),
      relay: env('HOST_RTC_RELAY') == '1',
      onPush: (p) {
        _last[p.topic] = p;
        _pushes.add(p);
      },
    ),
  };
  final _last = <String, HostPush>{};
  final _pushes = StreamController<HostPush>.broadcast();

  /// Changes on the Host for the topics listened to ([listen]). Only over
  /// the tunnel (`HOST_RTC`); plain HTTP has no push.
  Stream<HostPush> get pushes => _pushes.stream;

  /// Listens to a topic (a `/kv` key, `notes`, or `*`): its value now comes
  /// first, then every change. Kept across reconnects. When the topic is
  /// already listened to, the last value known is returned (for a script or
  /// page that joins later; it came to the others already).
  HostPush? listen(String topic) {
    _rtc?.listen(topic);
    final p = _last[topic];
    return p == null ? null : HostPush(p.topic, p.value, p.seq, initial: true);
  }

  Uri? get base {
    final s = env('HOST_URL');
    if (s.isEmpty) return null;
    final u = Uri.parse(s);
    return u.path.endsWith('/') ? u : u.replace(path: '${u.path}/');
  }

  bool get connected => _rtc != null || base != null;

  /// How the last answers came: `rtc host>host`, `rtc relay>host`, `http`.
  String get via => _rtc?.route ?? (base != null ? 'http' : 'none');

  /// The tunnel's numbers (connects, last connect time, route).
  Map<String, Object?> get stats => _rtc?.stats ?? {'via': via};

  /// `GET /notes`, `POST /notes` with a body... The answer:
  /// `{status, ok, json?, text?, ms, via}`, or `{status: 0, ok: false, error}`.
  Future<Map<String, Object?>> request(
    String method,
    String path, {
    Object? body,
    String? contentType,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final bytes = body == null
          ? null
          : body is List<int>
          ? body
          : utf8.encode(body is String ? body : jsonEncode(body));
      final ct =
          contentType ??
          (body == null
              ? null
              : body is String
              ? 'text/plain; charset=utf-8'
              : 'application/json');
      final a = await send(method, path, bytes, ct);
      final text = utf8.decode(a.bytes, allowMalformed: true);
      Object? json;
      if (a.contentType.contains('json')) {
        try {
          json = jsonDecode(text);
        } on Object {
          json = null;
        }
      }
      return {
        'status': a.status,
        'ok': a.status >= 200 && a.status < 300,
        if (json != null) 'json': json else 'text': text,
        'ms': sw.elapsedMilliseconds,
        'via': via,
      };
    } on Object catch (e) {
      return {
        'status': 0,
        'ok': false,
        'error': '$e',
        'ms': sw.elapsedMilliseconds,
        'via': via,
      };
    }
  }

  /// The raw answer (pages use it through `host://`). Throws a message.
  Future<HostAnswer> send(
    String method,
    String path,
    List<int>? body,
    String? contentType,
  ) async {
    final p = _checkPath(path);
    if (body != null && body.length > maxBody) throw 'body over 1 MB';
    final rtc = _rtc;
    if (rtc != null) {
      return rtc.send(method.toUpperCase(), p, body, contentType);
    }
    final b = base;
    if (b == null) throw 'no Host connected';
    final uri = b.resolve(p.substring(1));
    try {
      final req = await _client
          .openUrl(method.toUpperCase(), uri)
          .timeout(timeout);
      if (body != null) {
        if (contentType != null) {
          req.headers.set(HttpHeaders.contentTypeHeader, contentType);
        }
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close().timeout(timeout);
      final bytes = await res
          .fold<BytesBuilder>(BytesBuilder(), (a, c) => a..add(c))
          .timeout(timeout);
      return HostAnswer(
        res.statusCode,
        res.headers.contentType?.toString() ?? '',
        bytes.takeBytes(),
      );
    } on TimeoutException {
      throw 'the Host did not answer in ${timeout.inSeconds} s';
    } on SocketException catch (e) {
      throw 'the Host is not reachable (${e.message})';
    }
  }

  /// [path] if it stays on the Host.
  static String _checkPath(String path) {
    final p = path.trim();
    if (!p.startsWith('/') || p.startsWith('//') || p.contains('://')) {
      throw 'a path on the Host only (like /notes)';
    }
    return p;
  }
}

class _Pending {
  _Pending(this.done);

  final Completer<HostAnswer> done;
  int? status;
  String contentType = '';
  int size = 0;
  final bytes = BytesBuilder(copy: false);
}

/// One data channel `http` to the Host's peer: requests as JSON text,
/// answers as a JSON head and binary pieces (4 bytes of request id, then
/// the piece). Opened on the first request, opened again after it drops.
class _RtcTunnel {
  _RtcTunnel(this.signal, {required this.relay, required this.onPush});

  final Uri signal;
  final bool relay;
  final void Function(HostPush) onPush;

  /// Topics listened to; sent again on every (re)connect, and while there
  /// are any, a dropped tunnel is opened again by itself.
  final _topics = <String>{};
  Timer? _retry;
  Timer? _beat;
  var _pushCount = 0;
  var _lastPong = DateTime.now();

  /// While it listens, a ping every 2 s; no answer for 6 s means the Host's
  /// side is gone (ICE alone took about 18 s to say so), and the tunnel is
  /// opened again. About 60 bytes a ping.
  void _heartbeat(RTCPeerConnection pc, RTCDataChannel ch) {
    _beat?.cancel();
    _lastPong = DateTime.now();
    var n = 0;
    _beat = Timer.periodic(const Duration(seconds: 2), (t) {
      if (_pc != pc) {
        t.cancel();
        return;
      }
      if (_topics.isEmpty) return;
      if (DateTime.now().difference(_lastPong) > const Duration(seconds: 6)) {
        _drop(pc, 'no pong');
        return;
      }
      unawaited(ch.send(RTCDataChannelMessage(jsonEncode({'ping': ++n}))));
    });
  }

  void listen(String topic) {
    if (!_topics.add(topic)) return;
    final ch = _ch;
    if (ch != null) {
      unawaited(ch.send(RTCDataChannelMessage(jsonEncode({'sub': topic}))));
    } else {
      _reopenSoon(Duration.zero);
    }
  }

  void _reopenSoon(Duration after) {
    if (_topics.isEmpty || _retry?.isActive == true) return;
    _retry = Timer(after, () async {
      if (_ch != null) return;
      try {
        await (_opening ??= _open().whenComplete(() => _opening = null));
      } on Object {
        _reopenSoon(const Duration(seconds: 2));
      }
    });
  }

  RTCPeerConnection? _pc;
  RTCDataChannel? _ch;
  Future<void>? _opening;
  final _pending = <int, _Pending>{};
  var _next = 1;
  var _connects = 0;
  int? _connectMs;
  String route = 'rtc (not connected)';
  Map<String, int> _steps = {};
  String? _lastDrop;

  /// The largest request body sent in one message (base64 grows it by 4/3).
  static const maxRequest = 192 << 10;

  Map<String, Object?> get stats => {
    'via': route,
    'relay_only': relay,
    'connects': _connects,
    'connect_ms': _connectMs,
    'last_drop': _lastDrop,
    'topics': _topics.toList(),
    'pushes': _pushCount,
    'connect_steps_ms': _steps,
  };

  Future<HostAnswer> send(
    String method,
    String path,
    List<int>? body,
    String? contentType,
  ) async {
    if (body != null && body.length > maxRequest) {
      throw 'body over ${maxRequest >> 10} KB over the tunnel';
    }
    if (_ch == null) {
      await (_opening ??= _open().whenComplete(() => _opening = null));
    }
    final ch = _ch;
    if (ch == null) throw 'the Host is not reachable (no tunnel)';
    final id = _next++;
    final p = _pending[id] = _Pending(Completer());
    await ch.send(
      RTCDataChannelMessage(
        jsonEncode({
          'id': id,
          'method': method,
          'path': path,
          'ctype': ?contentType,
          if (body != null) 'body': base64Encode(body),
        }),
      ),
    );
    return p.done.future.timeout(
      HostLink.timeout,
      onTimeout: () {
        _pending.remove(id);
        // A tunnel that stopped answering (the Host's peer restarted, the
        // network changed) is opened again on the next request, instead of
        // waiting for ICE to call it failed.
        final pc = _pc;
        if (pc != null) _drop(pc, 'no answer');
        throw 'the Host did not answer in ${HostLink.timeout.inSeconds} s';
      },
    );
  }

  Future<void> _open() async {
    final sw = Stopwatch()..start();
    route = 'rtc (connecting)';
    final ice =
        (jsonDecode(await _http('GET', signal.resolve('ice')))
                as Map)['iceServers']
            as List;
    final steps = <String, int>{'ice_servers': sw.elapsedMilliseconds};
    final pc = await createPeerConnection({
      'iceServers': ice,
      'iceTransportPolicy': relay ? 'relay' : 'all',
      'sdpSemantics': 'unified-plan',
    });
    final ch = await pc.createDataChannel(
      'http',
      RTCDataChannelInit()..ordered = true,
    );
    final opened = Completer<void>();
    ch.onDataChannelState = (s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen && !opened.isCompleted) {
        opened.complete();
      }
      if (s == RTCDataChannelState.RTCDataChannelClosed) {
        _drop(pc, 'channel closed');
      }
    };
    ch.onMessage = _onMessage;
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _drop(pc, 'connection $s');
      }
    };
    // Trickle: the offer goes once the first candidates are in (or after
    // 1.5 s), the rest follow through /candidate. Waiting for all of them
    // took 8 s with every interface asking the TURN server.
    final early = <RTCIceCandidate>[];
    String? peerId;
    var ended = false;
    final first = Completer<void>();
    Future<void> trickle(RTCIceCandidate? c) => _http(
      'POST',
      signal.resolve('candidate'),
      jsonEncode({
        'id': peerId,
        'candidate': c?.candidate,
        'sdpMid': c?.sdpMid,
        'sdpMLineIndex': c?.sdpMLineIndex,
      }),
    ).catchError((Object _) => '');
    pc.onIceCandidate = (c) {
      if (c.candidate == null || c.candidate!.isEmpty) return;
      if (peerId == null) {
        early.add(c);
        if (!first.isCompleted) {
          Timer(const Duration(milliseconds: 300), () {
            if (!first.isCompleted) first.complete();
          });
        }
      } else {
        unawaited(trickle(c));
      }
    };
    pc.onIceGatheringState = (s) {
      if (s != RTCIceGatheringState.RTCIceGatheringStateComplete) return;
      if (!first.isCompleted) first.complete();
      ended = true;
      if (peerId != null) unawaited(trickle(null));
    };
    await pc.setLocalDescription(await pc.createOffer());
    await first.future.timeout(
      const Duration(milliseconds: 1500),
      onTimeout: () {},
    );
    steps['gathered'] = sw.elapsedMilliseconds;
    final local = await pc.getLocalDescription();
    final ans = jsonDecode(
      await _http(
        'POST',
        signal.resolve('offer'),
        jsonEncode({'sdp': local!.sdp, 'type': local.type, 'iceServers': ice}),
      ),
    ) as Map;
    steps['answered'] = sw.elapsedMilliseconds;
    await pc.setRemoteDescription(
      RTCSessionDescription(ans['sdp'] as String, ans['type'] as String),
    );
    peerId = ans['id'] as String;
    // Candidates already in the offer are sent again; the Host skips none
    // of them, and a repeat does no harm.
    for (final c in early) {
      unawaited(trickle(c));
    }
    if (ended) unawaited(trickle(null));
    try {
      await opened.future.timeout(const Duration(seconds: 20));
    } on TimeoutException {
      await pc.close();
      route = 'rtc (could not connect)';
      throw 'the Host is not reachable (no route in 20 s)';
    }
    _pc = pc;
    _ch = ch;
    _connects++;
    _connectMs = sw.elapsedMilliseconds;
    _steps = {...steps, 'open': sw.elapsedMilliseconds};
    for (final t in _topics) {
      unawaited(ch.send(RTCDataChannelMessage(jsonEncode({'sub': t}))));
    }
    _heartbeat(pc, ch);
    route = await _route(pc);
  }

  void _drop(RTCPeerConnection pc, String why) {
    if (_pc != pc) return;
    _lastDrop = why;
    _pc = null;
    _ch = null;
    route = 'rtc (dropped: $why)';
    for (final p in _pending.values) {
      if (!p.done.isCompleted) {
        p.done.completeError('the tunnel dropped ($why)');
      }
    }
    _pending.clear();
    unawaited(pc.close());
    _reopenSoon(const Duration(seconds: 1));
  }

  void _onMessage(RTCDataChannelMessage m) {
    if (!m.isBinary) {
      final h = (jsonDecode(m.text) as Map).cast<String, dynamic>();
      if (h.containsKey('pong')) {
        _lastPong = DateTime.now();
        return;
      }
      if (h['push'] case final String topic) {
        _pushCount++;
        onPush(
          HostPush(
            topic,
            h['value'],
            h['seq'] as int? ?? 0,
            initial: h['initial'] == true,
          ),
        );
        return;
      }
      final p = _pending[h['id'] as int];
      if (p == null) return;
      p
        ..status = h['status'] as int
        ..contentType = h['ctype'] as String? ?? ''
        ..size = h['size'] as int;
      _finishIfWhole(h['id'] as int, p);
      return;
    }
    final b = m.binary;
    if (b.length < 4) return;
    final id = ByteData.sublistView(b, 0, 4).getUint32(0);
    final p = _pending[id];
    if (p == null) return;
    p.bytes.add(Uint8List.sublistView(b, 4));
    _finishIfWhole(id, p);
  }

  void _finishIfWhole(int id, _Pending p) {
    final status = p.status;
    if (status == null || p.bytes.length < p.size) return;
    _pending.remove(id);
    p.done.complete(HostAnswer(status, p.contentType, p.bytes.takeBytes()));
  }

  /// "rtc relay>host 23 ms": the local and remote candidate types of the
  /// pair in use, and its round trip.
  static Future<String> _route(RTCPeerConnection pc) async {
    try {
      final stats = await pc.getStats();
      final byId = {for (final r in stats) r.id: r};
      StatsReport? pair;
      for (final r in stats) {
        if (r.type == 'transport') {
          pair = byId[r.values['selectedCandidatePairId']];
        }
      }
      pair ??= stats
          .where(
            (r) =>
                r.type == 'candidate-pair' &&
                r.values['nominated'] == true &&
                r.values['state'] == 'succeeded',
          )
          .firstOrNull;
      if (pair == null) return 'rtc';
      final l = byId[pair.values['localCandidateId']]?.values['candidateType'];
      final rr =
          byId[pair.values['remoteCandidateId']]?.values['candidateType'];
      final rtt = pair.values['currentRoundTripTime'];
      return 'rtc $l>$rr${rtt is num ? ' ${(rtt * 1000).round()} ms' : ''}';
    } on Object {
      return 'rtc';
    }
  }

  static Future<String> _http(String method, Uri uri, [String? body]) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await c.openUrl(method, uri);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(body);
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) throw 'signal $uri: ${res.statusCode} $text';
      return text;
    } finally {
      c.close();
    }
  }
}
