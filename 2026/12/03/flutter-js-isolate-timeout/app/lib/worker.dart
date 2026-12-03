import 'dart:async';
import 'dart:isolate';

import 'engine.dart';

/// Messages are plain lists so that nothing but primitives crosses.
///
/// main -> worker
///   ['eval', id, code, limitMs]     limitMs 0 = no limit
///   ['mode', 'batch' | 'each']
///   ['tick', on]                    50 ms timer driving __sg.tick
///   ['dispose']
/// worker -> main
///   ['ready', SendPort, createMicros, backend, interruptHandle]
///   ['set', key, value]             mode 'each': one message per change
///   ['changes', id, [[key, value], ...]]   mode 'batch': one per eval
///   ['done', id, ok, text, evalMicros]
class WorkerArgs {
  WorkerArgs(
    this.kind,
    this.toMain, {
    this.memoryLimit = 0,
    this.quickJsTimeoutMs = 0,
  });
  final String kind;
  final SendPort toMain;
  final int memoryLimit;
  final int quickJsTimeoutMs;
}

void workerMain(WorkerArgs args) {
  final sw = Stopwatch()..start();
  final inbox = ReceivePort();
  var mode = 'batch';
  var batch = <List<dynamic>>[];
  final toMain = args.toMain;

  final engine = ScriptEngine.create(
    args.kind,
    memoryLimit: args.memoryLimit,
    quickJsTimeoutMs: args.quickJsTimeoutMs,
    onHost: (msg) {
      switch (msg[0]) {
        case 'set':
          if (mode == 'each') {
            toMain.send(msg);
          } else {
            batch.add([msg[1], msg[2]]);
          }
          return true;
        case 'ask':
          return 'answer:${msg[1]}';
      }
      return null;
    },
  );
  toMain.send([
    'ready',
    inbox.sendPort,
    sw.elapsedMicroseconds,
    engine.backend,
    engine.interruptHandle,
  ]);

  final clock = Stopwatch()..start();
  Timer? ticker;

  void flush(int id) {
    if (mode == 'batch' && batch.isNotEmpty) {
      toMain.send(['changes', id, batch]);
      batch = [];
    }
  }

  inbox.listen((dynamic m) {
    final msg = m as List<dynamic>;
    switch (msg[0]) {
      case 'eval':
        final id = msg[1] as int;
        final limit = msg[3] as int;
        final t = Stopwatch()..start();
        engine.setLimit(limit > 0 ? Duration(milliseconds: limit) : null);
        final r = engine.eval(msg[2] as String);
        engine.pump();
        final us = t.elapsedMicroseconds;
        flush(id);
        toMain.send(['done', id, r.ok, r.text, us]);
      case 'mode':
        mode = msg[1] as String;
      case 'tick':
        ticker?.cancel();
        if (msg[1] == true) {
          ticker = Timer.periodic(const Duration(milliseconds: 50), (_) {
            engine.setLimit(const Duration(milliseconds: 250));
            engine.eval('__sg.tick(${clock.elapsedMilliseconds})');
            flush(-1);
          });
        }
      case 'dispose':
        ticker?.cancel();
        engine.dispose();
        inbox.close();
    }
  });
}

class EvalReply {
  EvalReply(this.ok, this.text, this.workerMicros, this.mainMicros);
  final bool ok;
  final String text;
  final int workerMicros;
  final int mainMicros;
}

/// The main isolate's side of one worker.
class ScriptWorker {
  ScriptWorker._(this.kind);

  final String kind;
  late final Isolate isolate;
  late final SendPort _toWorker;
  late final String backend;
  late final Object? interruptHandle;
  late final int spawnMicros; // Isolate.spawn -> 'ready' received
  late final int createMicros; // engine + prelude, inside the worker
  final _fromWorker = ReceivePort();
  final _exit = ReceivePort();
  final exited = Completer<void>();
  final _pending = <int, (Completer<EvalReply>, Stopwatch)>{};
  var _nextId = 1;

  /// The app's copy of the state, changed only by messages.
  final state = <String, dynamic>{};
  var changeMessages = 0;
  var changes = 0;
  void Function()? onChange;

  static Future<ScriptWorker> spawn(
    String kind, {
    int memoryLimit = 0,
    int quickJsTimeoutMs = 0,
  }) async {
    final w = ScriptWorker._(kind);
    final ready = Completer<List<dynamic>>();
    final sw = Stopwatch()..start();
    w._fromWorker.listen((dynamic m) {
      final msg = m as List<dynamic>;
      switch (msg[0]) {
        case 'ready':
          ready.complete(msg);
        case 'set':
          w.state[msg[1] as String] = msg[2];
          w.changeMessages++;
          w.changes++;
          w.onChange?.call();
        case 'changes':
          final list = msg[2] as List<dynamic>;
          for (final c in list) {
            w.state[(c as List)[0] as String] = c[1];
          }
          w.changeMessages++;
          w.changes += list.length;
          w.onChange?.call();
        case 'done':
          final p = w._pending.remove(msg[1]);
          if (p != null) {
            p.$1.complete(
              EvalReply(
                msg[2] as bool,
                msg[3] as String,
                msg[4] as int,
                p.$2.elapsedMicroseconds,
              ),
            );
          }
      }
    });
    w._exit.listen((_) {
      if (!w.exited.isCompleted) w.exited.complete();
      w._exit.close();
      w._fromWorker.close();
    });
    w.isolate = await Isolate.spawn(
      workerMain,
      WorkerArgs(
        kind,
        w._fromWorker.sendPort,
        memoryLimit: memoryLimit,
        quickJsTimeoutMs: quickJsTimeoutMs,
      ),
      onExit: w._exit.sendPort,
      debugName: 'script-$kind',
    );
    final msg = await ready.future;
    w.spawnMicros = sw.elapsedMicroseconds;
    w._toWorker = msg[1] as SendPort;
    w.createMicros = msg[2] as int;
    w.backend = msg[3] as String;
    w.interruptHandle = msg[4];
    return w;
  }

  Future<EvalReply> eval(String code, {int limitMs = 0}) {
    final id = _nextId++;
    final c = Completer<EvalReply>();
    _pending[id] = (c, Stopwatch()..start());
    _toWorker.send(['eval', id, code, limitMs]);
    return c.future;
  }

  void setMode(String mode) => _toWorker.send(['mode', mode]);
  void setTick(bool on) => _toWorker.send(['tick', on]);

  /// Asks the worker to release the engine and end by itself.
  Future<void> dispose() {
    _toWorker.send(['dispose']);
    return exited.future;
  }

  /// Kills the isolate. Returns the time until its exit message, or null if
  /// none came within [wait].
  Future<int?> kill({Duration wait = const Duration(seconds: 3)}) async {
    final sw = Stopwatch()..start();
    isolate.kill(priority: Isolate.immediate);
    try {
      await exited.future.timeout(wait);
      return sw.elapsedMicroseconds;
    } on TimeoutException {
      return null;
    }
  }
}
