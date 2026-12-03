import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:qjs/qjs.dart' as qjs;

import 'engine.dart';
import 'meter.dart';
import 'worker.dart';

typedef Json = Map<String, dynamic>;

const forever = 'while (true) {}';

class Experiments {
  Experiments(this.meter, this.log);

  final Meter meter;
  final void Function(String) log;

  static const names = [
    'basic',
    'block',
    'limit',
    'variants',
    'kill',
    'latency',
    'process',
    'kill_busy',
    'quickjs_bridge',
  ];

  Future<Object?> run(String name, String kind) => switch (name) {
    'basic' => basic(kind),
    'block' => block(kind),
    'limit' => limit(kind),
    'variants' => variants(kind),
    'kill' => kill(kind),
    'latency' => latency(kind),
    'process' => process(),
    'kill_busy' => killBusy(kind),
    'quickjs_bridge' => quickJsBridge(),
    _ => throw ArgumentError(name),
  };

  // -------------------------------------------------------------------------
  // 1. Does the engine run inside another isolate at all?
  // -------------------------------------------------------------------------
  Future<Json> basic(String kind) async {
    final out = <String, dynamic>{};
    final w = await ScriptWorker.spawn(kind);
    out['backend'] = w.backend;
    Future<String> ev(String code) async {
      final r = await w.eval(code, limitMs: 1000);
      return '${r.ok ? '' : '!'}${r.text}';
    }

    out['1+2'] = await ev('1+2');
    out['sync_host_return'] = await ev("sg.ask('x')");
    await ev(
      "sg.on('press', function (v) { sg.set('n', (sg.get('n') || 0) + v) }); 'ok'",
    );
    await ev("__sg.event('press', 2)");
    out['handler_state_n'] = w.state['n'];
    await ev("Promise.resolve(5).then(function (v) { sg.set('p', v) }); 'ok'");
    out['promise_state_p'] = w.state['p'];
    await ev("(async function () { await null; sg.set('a', 1) })(); 'ok'");
    out['async_state_a'] = w.state['a'];
    await ev(
      "sg.every(100, function () { sg.set('t', (sg.get('t') || 0) + 1) }); 'ok'",
    );
    w.setTick(true);
    await Future<void>.delayed(const Duration(milliseconds: 1050));
    w.setTick(false);
    out['timer_100ms_count_in_1050ms'] = w.state['t'];
    out['js_timezone_offset_min'] = await ev('new Date().getTimezoneOffset()');
    out['dart_timezone_offset_min'] = -DateTime.now().timeZoneOffset.inMinutes;
    out['js_local_hours_of_noon'] = await ev(
      'new Date(2026, 0, 1, 12).getHours()',
    );
    out['syntax_error'] = await ev('var = ;');
    out['throw'] = await ev("throw new Error('boom')");

    // A rough speed mark: fib(27), 5 runs, time inside the worker.
    await ev(
      'function fib(n) { return n < 2 ? n : fib(n - 1) + fib(n - 2) }; 0',
    );
    final fib = <int>[];
    for (var i = 0; i < 5; i++) {
      fib.add((await w.eval('fib(27)', limitMs: 20000)).workerMicros);
    }
    out['fib27_ms'] = statsMs(fib);
    await w.dispose();

    // Start-up cost: Isolate.spawn -> engine + prelude ready -> first eval.
    final spawn = <int>[], create = <int>[], first = <int>[];
    for (var i = 0; i < 20; i++) {
      final sw = Stopwatch()..start();
      final x = await ScriptWorker.spawn(kind);
      await x.eval('1+2', limitMs: 250);
      first.add(sw.elapsedMicroseconds);
      spawn.add(x.spawnMicros);
      create.add(x.createMicros);
      await x.dispose();
    }
    out['spawn_to_ready_ms'] = statsMs(spawn);
    out['engine_create_in_worker_ms'] = statsMs(create);
    out['spawn_to_first_result_ms'] = statsMs(first);

    // The same engine made on the UI isolate, for comparison.
    final same = <int>[];
    for (var i = 0; i < 20; i++) {
      final sw = Stopwatch()..start();
      final e = ScriptEngine.create(kind, onHost: (_) => null);
      e.eval('1+2');
      same.add(sw.elapsedMicroseconds);
      e.dispose();
    }
    out['create_on_ui_isolate_ms'] = statsMs(same);

    // Two engines in one isolate: whose host function answers?
    final a = ScriptEngine.create(kind, onHost: (_) => 'A');
    final b = ScriptEngine.create(kind, onHost: (_) => 'B');
    out['two_engines_one_isolate'] = {
      'a_asks': a.eval("sg.ask('q')").text,
      'b_asks': b.eval("sg.ask('q')").text,
    };
    a.dispose();
    b.dispose();
    return out;
  }

  // -------------------------------------------------------------------------
  // 2. Does the UI isolate keep running while a script spins?
  // -------------------------------------------------------------------------
  Future<Json> block(String kind) async {
    const win = Duration(seconds: 3);
    final out = <String, dynamic>{};
    final idle = <Json>[];
    for (var i = 0; i < 3; i++) {
      idle.add(await meter.window(win));
    }
    out['idle'] = idle;

    // Same isolate: a script that spins for 1 s (bounded, or the app is gone).
    final e = ScriptEngine.create(kind, onHost: (_) => null);
    final same = <Json>[];
    for (var i = 0; i < 3; i++) {
      same.add(
        await meter.window(
          win,
          during: () async {
            await Future<void>.delayed(const Duration(milliseconds: 500));
            e.eval('var t = Date.now(); while (Date.now() - t < 1000) {}');
          },
        ),
      );
    }
    e.dispose();
    out['same_isolate_1s_loop'] = same;

    // Worker isolate: while(true){} with a 2.5 s limit, inside a 3 s window.
    final w = await ScriptWorker.spawn(kind);
    final other = <Json>[];
    for (var i = 0; i < 3; i++) {
      late EvalReply r;
      final m = await meter.window(
        win,
        during: () async {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          r = await w.eval(forever, limitMs: 2500);
        },
      );
      other.add({
        ...m,
        'script_ran_ms': r.workerMicros / 1000,
        'reply': '${r.ok ? '' : '!'}${_short(r.text)}',
      });
    }
    await w.dispose();
    out['worker_isolate_infinite_loop_2500ms_limit'] = other;
    return out;
  }

  // -------------------------------------------------------------------------
  // 3a. The engine's own time limit
  // -------------------------------------------------------------------------
  Future<Json> limit(String kind) async {
    final out = <String, dynamic>{};
    final w = await ScriptWorker.spawn(kind);
    out['backend'] = w.backend;
    if (kind == 'flutter_js') {
      out['jsc_symbol_lookup_error'] = JscTimeLimit.lookupError;
    }
    await w.eval('globalThis.keep = 41; 0');
    for (final ms in [250, 1000]) {
      final stop = <int>[], stopWorker = <int>[], next = <int>[];
      final replies = <String>{}, after = <String>{};
      for (var i = 0; i < 10; i++) {
        final r = await w.eval(forever, limitMs: ms);
        stop.add(r.mainMicros);
        stopWorker.add(r.workerMicros);
        replies.add('${r.ok ? '' : '!'}${_short(r.text)}');
        final r2 = await w.eval('keep + 1', limitMs: 250);
        next.add(r2.mainMicros);
        after.add('${r2.ok ? '' : '!'}${r2.text}');
      }
      out['limit_${ms}ms'] = {
        'stopped_after_ms_seen_by_app': statsMs(stop),
        'stopped_after_ms_in_worker': statsMs(stopWorker),
        'reply_of_stopped_script': replies.toList(),
        'next_eval_same_context_ms': statsMs(next),
        'next_eval_result (expects 42)': after.toList(),
      };
    }
    // A script that ends in time is not affected by an old limit.
    final quick = <int>[];
    for (var i = 0; i < 100; i++) {
      quick.add((await w.eval('keep + 1', limitMs: 250)).workerMicros);
    }
    out['normal_eval_with_limit_ms_in_worker'] = statsMs(quick);
    final quick0 = <int>[];
    for (var i = 0; i < 100; i++) {
      quick0.add((await w.eval('keep + 1')).workerMicros);
    }
    out['normal_eval_without_limit_ms_in_worker'] = statsMs(quick0);

    // Is the limit per call, or one budget for all calls? 20 calls of ~100 ms
    // each under a 250 ms limit.
    var finished = 0;
    for (var i = 0; i < 20; i++) {
      final r = await w.eval(
        "var t = Date.now(); while (Date.now() - t < 100) {}; 'fin'",
        limitMs: 250,
      );
      if (r.text == 'fin') finished++;
    }
    out['20_calls_of_100ms_under_250ms_limit_finished'] = finished;
    await w.dispose();
    return out;
  }

  /// Scripts that try to get around the limit. Any of these may hang its
  /// worker for good, so each gets a fresh worker and 6 s of patience.
  Future<Json> variants(String kind) async {
    final cases = <String, String>{
      'catch': 'try { while (true) {} } catch (e) { while (true) {} }',
      'finally':
          "try { while (true) {} } finally { sg.set('finally_ran', 1) }",
      'handler_from_event':
          "sg.on('h', function () { while (true) {} }); __sg.event('h')",
      'host_calls_in_loop': "while (true) { sg.ask('x') }",
      'recursion': '(function f() { return f() + 1 })()',
      'promise_chain':
          "(function f() { Promise.resolve().then(f) })(); 'queued'",
      'async_loop':
          "(async function () { while (true) { await null } })(); 'queued'",
      'regex_backtracking':
          "/(a+)+\$/.test('aaaaaaaaaaaaaaaaaaaaaaaaaa!')",
      'array_alloc_64mb_limit':
          'var a = []; while (true) { a.push(new Array(1000).fill(1.5)) }',
    };
    final out = <String, dynamic>{};
    for (final c in cases.entries) {
      final runs = <Json>[];
      for (var i = 0; i < 3; i++) {
        // Only qjs has a memory limit to give.
        if (c.key.startsWith('array_alloc') && kind != 'qjs') {
          runs.add({'skipped': 'no memory limit in this engine: not run'});
          break;
        }
        final w = await ScriptWorker.spawn(
          kind,
          memoryLimit: 64 * 1024 * 1024,
          quickJsTimeoutMs: 250, // flutter_js's QuickJS bridge only
        );
        final rss0 = ProcessInfo.currentRss;
        final sw = Stopwatch()..start();
        try {
          final r = await w
              .eval(c.value, limitMs: 250)
              .timeout(const Duration(seconds: 6));
          final r2 = await w
              .eval("'alive'", limitMs: 250)
              .timeout(const Duration(seconds: 6));
          runs.add({
            'stopped_after_ms': r.mainMicros / 1000,
            'reply': '${r.ok ? '' : '!'}${_short(r.text)}',
            'next_eval': '${r2.ok ? '' : '!'}${_short(r2.text)}',
            'next_eval_ms': r2.mainMicros / 1000,
            if (c.key == 'finally') 'finally_ran': w.state['finally_ran'],
            if (c.key.startsWith('array_alloc'))
              'rss_growth_mb': (ProcessInfo.currentRss - rss0) ~/ (1 << 20),
          });
          await w.dispose().timeout(const Duration(seconds: 3));
        } on TimeoutException {
          runs.add({
            'hung': true,
            'waited_ms': sw.elapsedMilliseconds,
            'kill_exit_ms': _ms(
              await w.kill(wait: const Duration(seconds: 2)),
            ),
          });
          break; // a thread is spinning now; more runs would only add heat
        }
      }
      out[c.key] = runs;
      log('variants $kind ${c.key}: ${runs.last}');
    }
    return out;
  }

  /// flutter_js on Android / Windows / Linux: its QuickJS bridge takes a
  /// timeout only when the runtime is made (`QuickJsRuntime2(timeout:)`).
  Future<Json> quickJsBridge() async {
    final out = <String, dynamic>{};
    final w = await ScriptWorker.spawn('flutter_js', quickJsTimeoutMs: 250);
    out['backend'] = w.backend;
    await w.eval('globalThis.keep = 41; 0');
    final stop = <int>[], next = <int>[];
    final replies = <String>{}, after = <String>{};
    for (var i = 0; i < 10; i++) {
      try {
        final r = await w.eval(forever).timeout(const Duration(seconds: 10));
        stop.add(r.mainMicros);
        replies.add('${r.ok ? '' : '!'}${_short(r.text)}');
        final r2 = await w.eval('keep + 1');
        next.add(r2.mainMicros);
        after.add('${r2.ok ? '' : '!'}${r2.text}');
      } on TimeoutException {
        out['hung'] = true;
        break;
      }
    }
    out['timeout_250ms'] = {
      'stopped_after_ms_seen_by_app': statsMs(stop),
      'reply_of_stopped_script': replies.toList(),
      'next_eval_same_context_ms': statsMs(next),
      'next_eval_result (expects 42)': after.toList(),
    };
    if (out['hung'] != true) {
      // The handler measures with clock(): does it count while the script
      // only waits? 20 calls of 100 ms each must all finish.
      var finished = 0;
      for (var i = 0; i < 20; i++) {
        final r = await w.eval(
          "var t = Date.now(); while (Date.now() - t < 100) {}; 'fin'",
        );
        if (r.text == 'fin') finished++;
      }
      out['20_calls_of_100ms_under_250ms_timeout_finished'] = finished;
      final r = await w
          .eval("/(a+)+\$/.test('aaaaaaaaaaaaaaaaaaaaaaaaaa!')")
          .timeout(const Duration(seconds: 60));
      out['regex_backtracking'] = {
        'ms': r.mainMicros / 1000,
        'reply': '${r.ok ? '' : '!'}${_short(r.text)}',
      };
      await w.dispose();
    }
    return out;
  }

  // -------------------------------------------------------------------------
  // 3b. Isolate.kill
  // -------------------------------------------------------------------------
  Future<Json> kill(String kind) async {
    final out = <String, dynamic>{};
    final idle = <int>[];
    for (var i = 0; i < 10; i++) {
      final w = await ScriptWorker.spawn(kind);
      await w.eval('1+2');
      idle.add((await w.kill())!);
    }
    out['kill_idle_worker_exit_ms'] = statsMs(idle);

    // Kill while the script spins under a 250 ms limit: the isolate can only
    // end when the engine gives the thread back.
    final limited = <int>[];
    for (var i = 0; i < 10; i++) {
      final w = await ScriptWorker.spawn(kind);
      unawaited(w.eval(forever, limitMs: 250));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final ms = await w.kill();
      limited.add(ms ?? -1);
    }
    out['kill_20ms_into_infinite_loop_with_250ms_limit_exit_ms'] = statsMs(
      limited,
    );

    // What a killed worker leaves behind. Each worker holds a 16 MB typed
    // array. RSS alone misleads here (freed pages can stay counted), so the
    // macOS physical footprint is recorded too.
    const hold = "globalThis.big = new Float64Array(2000000).fill(1.5); 'ok'";
    Future<Json> cycles(bool dispose) async {
      for (var i = 0; i < 30; i++) {
        final w = await ScriptWorker.spawn(kind);
        await w.eval(hold);
        if (dispose) {
          await w.dispose();
        } else {
          await w.kill();
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return memory();
    }

    out['memory_mb'] = {
      'start': memory(),
      'after_30_workers_disposed': await cycles(true),
      'after_30_more_workers_killed_without_dispose': await cycles(false),
      'after_30_more_workers_disposed': await cycles(true),
    };
    return out;
  }

  /// Kill a worker whose script spins with no limit. Run last and alone: with
  /// JavaScriptCore the thread never comes back.
  Future<Json> killBusy(String kind) async {
    final out = <String, dynamic>{};
    final w = await ScriptWorker.spawn(kind);
    out['backend'] = w.backend;
    unawaited(w.eval(forever));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    out['kill_exit_ms (null = no exit within 3 s)'] = _ms(await w.kill());

    Future<Json> second() async {
      final cpu0 = processCpuMicros();
      final m = await meter.window(const Duration(seconds: 1));
      return {
        'process_cpu_s_per_wall_s': (processCpuMicros() - cpu0) / 1e6,
        'fps': m['fps'],
        'max_frame_gap_ms': m['max_frame_gap_ms'],
      };
    }

    out['after_kill'] = await second();

    final handle = w.interruptHandle;
    if (handle is qjs.JSInterruptHandle) {
      final sw = Stopwatch()..start();
      out['interrupt_from_ui_isolate_returned'] = handle.requestInterrupt();
      try {
        await w.exited.future.timeout(const Duration(seconds: 3));
        out['exit_after_interrupt_ms'] = sw.elapsedMicroseconds / 1000;
      } on TimeoutException {
        out['exit_after_interrupt_ms'] = null;
      }
    } else if (handle is int) {
      // JavaScriptCore: try to set a limit on the busy group from a third
      // isolate (never from the UI isolate: it may block on the VM's lock).
      final sw = Stopwatch()..start();
      try {
        final back = ReceivePort();
        await Isolate.spawn(_lateJscLimit, [handle, back.sendPort]);
        await back.first.timeout(const Duration(seconds: 3));
        out['set_limit_from_third_isolate_returned_ms'] =
            sw.elapsedMicroseconds / 1000;
      } on TimeoutException {
        out['set_limit_from_third_isolate_returned_ms'] = null;
      }
      try {
        await w.exited.future.timeout(const Duration(seconds: 3));
        out['exit_after_late_limit_ms'] = sw.elapsedMicroseconds / 1000;
      } on TimeoutException {
        out['exit_after_late_limit_ms'] = null;
      }
    }
    out['afterwards'] = await second();
    return out;
  }

  // -------------------------------------------------------------------------
  // 3c. Another process (desktop only): the system's `jsc` shell
  // -------------------------------------------------------------------------
  Future<Json> process() async {
    const jsc =
        '/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc';
    if (!File(jsc).existsSync()) return {'skipped': 'no jsc helper'};
    final start = <int>[], killed = <int>[], fresh = <int>[];
    for (var i = 0; i < 10; i++) {
      final sw = Stopwatch()..start();
      final p = await Process.start(jsc, ['-e', forever]);
      start.add(sw.elapsedMicroseconds);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final k = Stopwatch()..start();
      p.kill(ProcessSignal.sigkill);
      await p.exitCode;
      killed.add(k.elapsedMicroseconds);
      final f = Stopwatch()..start();
      final r = await Process.run(jsc, ['-e', 'print(1+2)']);
      if ('${r.stdout}'.trim() == '3') fresh.add(f.elapsedMicroseconds);
    }
    return {
      'process_start_ms': statsMs(start),
      'sigkill_to_exit_ms': statsMs(killed),
      'fresh_process_to_first_result_ms': statsMs(fresh),
    };
  }

  // -------------------------------------------------------------------------
  // 4. Cost of the one-way messages
  // -------------------------------------------------------------------------
  Future<Json> latency(String kind) async {
    const n = 1000;
    const handler =
        "sg.on('press', function (v) { sg.set('n', (sg.get('n') || 0) + v) });"
        "sg.on('flood', function (n) { for (var i = 0; i < n; i++) sg.set('k' + (i % 100), i) });"
        " 'ok'";
    const press = "__sg.event('press', 1)";
    final out = <String, dynamic>{};

    // Same isolate, synchronous: the previous lab's shape.
    {
      final state = <String, dynamic>{};
      final e = ScriptEngine.create(
        kind,
        onHost: (msg) {
          if (msg[0] == 'set') state[msg[1] as String] = msg[2];
          return true;
        },
      );
      e.eval(handler);
      final t = <int>[];
      for (var i = 0; i < n; i++) {
        final sw = Stopwatch()..start();
        e.setLimit(const Duration(milliseconds: 250));
        e.eval(press);
        t.add(sw.elapsedMicroseconds);
        if (i % 50 == 49) await Future<void>.delayed(Duration.zero);
      }
      out['same_isolate_sync_ms'] = {...statsMs(t), 'final_n': state['n']};
      e.dispose();
    }

    for (final mode in ['batch', 'each']) {
      final w = await ScriptWorker.spawn(kind);
      w.setMode(mode);
      await w.eval(handler);
      // One at a time: send the event, wait until the app's copy changed.
      final t = <int>[];
      for (var i = 0; i < n; i++) {
        final sw = Stopwatch()..start();
        final changed = Completer<int>();
        w.onChange = () {
          if (!changed.isCompleted) changed.complete(sw.elapsedMicroseconds);
        };
        final done = w.eval(press, limitMs: 250);
        t.add(await changed.future);
        await done;
      }
      w.onChange = null;
      out['worker_${mode}_press_to_app_state_ms'] = {
        ...statsMs(t),
        'final_n': w.state['n'],
      };

      // Pipelined: 10,000 events sent at once.
      {
        const k = 10000;
        late int micros;
        final m = await meter.window(
          Duration.zero,
          during: () async {
            final sw = Stopwatch()..start();
            final fs = [
              for (var i = 0; i < k; i++) w.eval(press, limitMs: 250),
            ];
            await Future.wait(fs);
            micros = sw.elapsedMicroseconds;
          },
        );
        out['worker_${mode}_10000_events_pipelined'] = {
          'total_ms': micros / 1000,
          'events_per_s': (k / (micros / 1e6)).round(),
          'final_n': w.state['n'],
          'ui': m,
        };
      }

      // Flood from the script: 100,000 sg.set in one handler.
      {
        const k = 100000;
        final before = w.changeMessages;
        final beforeChanges = w.changes;
        late EvalReply r;
        final m = await meter.window(
          Duration.zero,
          during: () async {
            r = await w.eval("__sg.event('flood', $k)", limitMs: 30000);
          },
        );
        out['worker_${mode}_100000_sets_in_one_handler'] = {
          'script_ms_in_worker': r.workerMicros / 1000,
          'until_app_has_all_ms': r.mainMicros / 1000,
          'messages': w.changeMessages - before,
          'changes': w.changes - beforeChanges,
          'changes_per_s': (k / (r.mainMicros / 1e6)).round(),
          'ui': m,
        };
      }
      await w.dispose();
    }
    return out;
  }
}

void _lateJscLimit(List<dynamic> args) {
  JscTimeLimit.instance!.set(Pointer.fromAddress(args[0] as int), 0.05);
  (args[1] as SendPort).send(true);
}

Json memory() => {
  'rss': ProcessInfo.currentRss ~/ (1 << 20),
  'footprint': footprintMb(),
};

String _short(String s) {
  final one = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length > 80 ? '${one.substring(0, 80)}…' : one;
}

double? _ms(int? micros) => micros == null ? null : micros / 1000;
