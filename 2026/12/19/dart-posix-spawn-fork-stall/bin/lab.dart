// fork (dart:io Process.run) vs posix_spawn (dart:ffi) from a Dart process
// made large, measuring how long the main isolate stops while a child starts.
//
//   dart run bin/lab.dart --regions 10000 --region-kb 1024 --runs 10 --out results/x.json
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'spawn.dart';

final _libc = DynamicLibrary.process();
final _mmap = _libc
    .lookupFunction<
      Pointer<Uint8> Function(Pointer<Void>, IntPtr, Int32, Int32, Int32, Int64),
      Pointer<Uint8> Function(Pointer<Void>, int, int, int, int, int)
    >('mmap');
final _mprotect = _libc
    .lookupFunction<
      Int32 Function(Pointer<Uint8>, IntPtr, Int32),
      int Function(Pointer<Uint8>, int, int)
    >('mprotect');

const _protRead = 1, _protWrite = 2, _mapPrivate = 0x0002, _mapAnon = 0x1000;

/// [regions] separate mappings of [regionKb] KB each, every page written, every
/// other one made read-only so the kernel cannot merge them into one entry.
void inflate(int regions, int regionKb) {
  final size = regionKb * 1024;
  for (var i = 0; i < regions; i++) {
    final p = _mmap(nullptr, size, _protRead | _protWrite, _mapPrivate | _mapAnon, -1, 0);
    if (p.address == -1 || p == nullptr) throw StateError('mmap failed at $i');
    for (var o = 0; o < size; o += 16384) {
      p[o] = 1;
    }
    if (i.isOdd) _mprotect(p, size, _protRead);
  }
}

/// Ticks every millisecond on the main isolate, each tick also mallocing (as
/// the Flutter engine and the Dart VM do all the time), and keeps the times.
class Ticker {
  final times = <int>[];
  final _sw = Stopwatch()..start();
  late final Timer _t = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final p = malloc<Uint8>(256);
    p[0] = 1;
    malloc.free(p);
    times.add(_sw.elapsedMicroseconds);
  });
  void start() => _t;
  int get now => _sw.elapsedMicroseconds;
  void stop() => _t.cancel();

  /// The longest time between two ticks (or a tick and an edge) in [from, to].
  int maxGap(int from, int to) {
    var last = from, gap = 0;
    for (final t in times) {
      if (t < from) continue;
      if (t > to) break;
      if (t - last > gap) gap = t - last;
      last = t;
    }
    return to - last > gap ? to - last : gap;
  }
}

Future<void> main(List<String> args) async {
  int arg(String name, int fallback) {
    final i = args.indexOf('--$name');
    return i < 0 ? fallback : int.parse(args[i + 1]);
  }

  final outIndex = args.indexOf('--out');
  final out = outIndex < 0 ? null : args[outIndex + 1];
  final regions = arg('regions', 0), regionKb = arg('region-kb', 1024), runs = arg('runs', 10);
  final scratch = Directory.systemTemp.createTempSync('spawnlab');

  final inflateSw = Stopwatch()..start();
  inflate(regions, regionKb);
  final rss = ProcessInfo.currentRss;
  stdout.writeln(
    'regions=$regions x ${regionKb}KB, rss=${(rss / 1e9).toStringAsFixed(2)} GB, '
    'inflated in ${inflateSw.elapsedMilliseconds} ms',
  );

  final ticker = Ticker()..start();
  await Future<void>.delayed(const Duration(milliseconds: 200));
  final env = {'PATH': '/usr/bin:/bin', 'LAB': 'posix_spawn'};
  const exe = '/bin/sh';
  const argv = ['-c', r'printf "%s" "$LAB"; exit 3'];

  final methods = <String, Future<(int?, String, int?)> Function()>{
    'fork_main': () async {
      final r = await Process.run(exe, argv, environment: env, includeParentEnvironment: false);
      return (r.exitCode, '${r.stdout}', null);
    },
    'fork_worker': () async {
      final (code, text) = await Isolate.run(() async {
        final r = await Process.run(exe, argv, environment: env, includeParentEnvironment: false);
        return (r.exitCode, '${r.stdout}');
      });
      return (code, text, null);
    },
    'posix_spawn_main': () async {
      final r = await spawnRun(exe, argv, env, scratch);
      return (r.exitCode, r.stdout, r.spawnMicros);
    },
  };

  final report = <String, Object?>{
    'regions': regions,
    'region_kb': regionKb,
    'rss_bytes': rss,
    'dart': Platform.version,
    'os': Platform.operatingSystemVersion,
    'methods': <String, Object?>{},
  };
  for (final MapEntry(key: name, value: run) in methods.entries) {
    final rows = <Map<String, Object?>>[];
    for (var i = 0; i < runs; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final from = ticker.now;
      final (code, text, spawnUs) = await run();
      final to = ticker.now;
      rows.add({
        'total_us': to - from,
        'main_max_gap_us': ticker.maxGap(from, to),
        'spawn_call_us': ?spawnUs,
        'exit_code': code,
        'stdout_ok': text == 'posix_spawn',
      });
    }
    int med(String k) {
      final v = [for (final r in rows) r[k] as int]..sort();
      return v[v.length ~/ 2];
    }

    int mx(String k) => [for (final r in rows) r[k] as int].reduce((a, b) => a > b ? a : b);
    final summary = {
      'total_ms_median': med('total_us') / 1000,
      'main_max_gap_ms_median': med('main_max_gap_us') / 1000,
      'main_max_gap_ms_max': mx('main_max_gap_us') / 1000,
      if (rows.first.containsKey('spawn_call_us'))
        'spawn_call_ms_median': med('spawn_call_us') / 1000,
      'all_exit_3': rows.every((r) => r['exit_code'] == 3),
      'all_stdout_ok': rows.every((r) => r['stdout_ok'] == true),
    };
    (report['methods'] as Map)[name] = {'summary': summary, 'runs': rows};
    stdout.writeln('$name: ${jsonEncode(summary)}');
  }

  // dart:io reaps its own children: does it take ours while one of its own runs?
  final sleeper = await Process.start('/bin/sleep', ['2']);
  final during = await spawnRun(exe, argv, env, scratch);
  await sleeper.exitCode;
  report['spawn_while_dart_process_runs'] = {
    'exit_code': during.exitCode,
    'stdout_ok': during.stdout == 'posix_spawn',
  };
  stdout.writeln(
    'posix_spawn while a dart:io process runs: exit=${during.exitCode} stdout_ok=${during.stdout == 'posix_spawn'}',
  );

  ticker.stop();
  scratch.deleteSync(recursive: true);
  if (out != null) {
    File(out).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  }
}
