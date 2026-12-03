import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/scheduler.dart';

/// Counts the UI isolate's frames and a 10 ms timer, to see whether the UI
/// isolate keeps running.
class Meter {
  final _clock = Stopwatch()..start();
  final _frames = <int>[];
  final _ticks = <int>[];
  var _recording = false;

  void start() {
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      if (_recording) _frames.add(_clock.elapsedMicroseconds);
    });
    Timer.periodic(const Duration(milliseconds: 10), (_) {
      if (_recording) _ticks.add(_clock.elapsedMicroseconds);
    });
  }

  /// Records for [length] (or until [during] ends, whichever is later).
  Future<Map<String, dynamic>> window(
    Duration length, {
    Future<void> Function()? during,
  }) async {
    _frames.clear();
    _ticks.clear();
    final t0 = _clock.elapsedMicroseconds;
    _recording = true;
    await Future.wait([Future<void>.delayed(length), ?during?.call()]);
    _recording = false;
    final t1 = _clock.elapsedMicroseconds;
    double maxGap(List<int> xs) {
      var last = t0;
      var gap = 0;
      for (final x in [...xs, t1]) {
        if (x - last > gap) gap = x - last;
        last = x;
      }
      return gap / 1000;
    }

    final secs = (t1 - t0) / 1e6;
    return {
      'window_s': _r(secs),
      'frames': _frames.length,
      'fps': _r(_frames.length / secs),
      'max_frame_gap_ms': _r(maxGap(_frames)),
      'timer_ticks': _ticks.length,
      'max_timer_gap_ms': _r(maxGap(_ticks)),
    };
  }
}

double _r(double v) => (v * 1000).round() / 1000;

/// n / min / median / p95 / max / mean of microsecond samples, in ms.
Map<String, dynamic> statsMs(List<int> micros) {
  if (micros.isEmpty) return {'n': 0};
  final s = [...micros]..sort();
  double at(double q) => s[((s.length - 1) * q).round()] / 1000;
  return {
    'n': s.length,
    'min': _r(at(0)),
    'median': _r(at(0.5)),
    'p95': _r(at(0.95)),
    'max': _r(at(1)),
    'mean': _r(s.reduce((a, b) => a + b) / s.length / 1000),
  };
}

typedef _GetrusageC = Int32 Function(Int32, Pointer<Int64>);
typedef _GetrusageDart = int Function(int, Pointer<Int64>);

/// User + system CPU time of this process, in microseconds (all threads).
int processCpuMicros() {
  if (!(Platform.isMacOS || Platform.isLinux || Platform.isAndroid)) return 0;
  final f = DynamicLibrary.process()
      .lookupFunction<_GetrusageC, _GetrusageDart>('getrusage');
  final buf = calloc<Int64>(32);
  try {
    f(0, buf);
    // struct timeval { long tv_sec; int/long tv_usec; } ru_utime, ru_stime
    final uUsec = buf[1] & 0xffffffff;
    final sUsec = buf[3] & 0xffffffff;
    return (buf[0] + buf[2]) * 1000000 + uUsec + sUsec;
  } finally {
    calloc.free(buf);
  }
}

typedef _ProcRusageC = Int32 Function(Int32, Int32, Pointer<Uint64>);
typedef _ProcRusageDart = int Function(int, int, Pointer<Uint64>);

/// macOS "physical footprint" in MB (what Activity Monitor shows as Memory).
/// Unlike RSS it leaves out pages the allocator has freed but not yet given
/// back. Null on other systems.
int? footprintMb() {
  if (!Platform.isMacOS) return null;
  final f = DynamicLibrary.process()
      .lookupFunction<_ProcRusageC, _ProcRusageDart>('proc_pid_rusage');
  final buf = calloc<Uint64>(64);
  try {
    if (f(pid, 0, buf) != 0) return null;
    // struct rusage_info_v0: uuid[16], then 8-byte fields; phys_footprint is
    // the 8th of them.
    return buf[2 + 7] ~/ (1 << 20);
  } finally {
    calloc.free(buf);
  }
}
