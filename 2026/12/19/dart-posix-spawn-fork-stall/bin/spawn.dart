// Starting a child process with posix_spawn(2) through dart:ffi (macOS), so the
// parent is never forked. Output goes to files; the exit is read with waitpid.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final _libc = DynamicLibrary.process();

final _posixSpawn = _libc
    .lookupFunction<
      Int32 Function(
        Pointer<Int32>,
        Pointer<Utf8>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Utf8>>,
        Pointer<Pointer<Utf8>>,
      ),
      int Function(
        Pointer<Int32>,
        Pointer<Utf8>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Utf8>>,
        Pointer<Pointer<Utf8>>,
      )
    >('posix_spawn');
final _faInit = _libc
    .lookupFunction<Int32 Function(Pointer<Pointer<Void>>), int Function(Pointer<Pointer<Void>>)>(
      'posix_spawn_file_actions_init',
    );
final _faDestroy = _libc
    .lookupFunction<Int32 Function(Pointer<Pointer<Void>>), int Function(Pointer<Pointer<Void>>)>(
      'posix_spawn_file_actions_destroy',
    );
final _faAddOpen = _libc
    .lookupFunction<
      Int32 Function(Pointer<Pointer<Void>>, Int32, Pointer<Utf8>, Int32, Uint16),
      int Function(Pointer<Pointer<Void>>, int, Pointer<Utf8>, int, int)
    >('posix_spawn_file_actions_addopen');
final _attrInit = _libc
    .lookupFunction<Int32 Function(Pointer<Pointer<Void>>), int Function(Pointer<Pointer<Void>>)>(
      'posix_spawnattr_init',
    );
final _attrDestroy = _libc
    .lookupFunction<Int32 Function(Pointer<Pointer<Void>>), int Function(Pointer<Pointer<Void>>)>(
      'posix_spawnattr_destroy',
    );
final _attrSetFlags = _libc
    .lookupFunction<
      Int32 Function(Pointer<Pointer<Void>>, Int16),
      int Function(Pointer<Pointer<Void>>, int)
    >('posix_spawnattr_setflags');
final _waitpid = _libc
    .lookupFunction<
      Int32 Function(Int32, Pointer<Int32>, Int32),
      int Function(int, Pointer<Int32>, int)
    >('waitpid', isLeaf: true);
final _kill = _libc.lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
  'kill',
  isLeaf: true,
);
final _errno = _libc.lookupFunction<Pointer<Int32> Function(), Pointer<Int32> Function()>(
  '__error',
  isLeaf: true,
);

// macOS values.
const _oRdonly = 0x0000, _oWronly = 0x0001, _oCreat = 0x0200, _oTrunc = 0x0400;
const _posixSpawnCloexecDefault = 0x4000; // no inherited descriptor but 0, 1, 2
const _wnohang = 1;
const _echild = 10, _esrch = 3;

class SpawnResult {
  SpawnResult(this.exitCode, this.stdout, this.stderr, this.spawnMicros);

  /// Written by the shell in between; null only when the shell itself died.
  final int? exitCode;
  final String stdout, stderr;

  /// How long the posix_spawn call itself took.
  final int spawnMicros;
}

/// Runs [executable] with [arguments] and [environment] (only these
/// variables), stdin from /dev/null, stdout and stderr into files in [scratch].
/// The call into posix_spawn is synchronous and short; the wait polls.
Future<SpawnResult> spawnRun(
  String executable,
  List<String> arguments,
  Map<String, String> environment,
  Directory scratch, {
  Duration poll = const Duration(milliseconds: 5),
}) async {
  final id = '${pid}_${DateTime.now().microsecondsSinceEpoch}';
  final outFile = File('${scratch.path}/spawn_$id.out');
  final errFile = File('${scratch.path}/spawn_$id.err');
  // dart:io reaps every child while a Process of its own runs, ours too, and
  // then waitpid cannot tell the code. A shell in between writes it to fd 3.
  final codeFile = File('${scratch.path}/spawn_$id.code');
  final childPid = using((arena) {
    final fa = arena<Pointer<Void>>();
    final attr = arena<Pointer<Void>>();
    _check(_faInit(fa), 'file_actions_init');
    _check(_attrInit(attr), 'spawnattr_init');
    try {
      _check(_faAddOpen(fa, 0, '/dev/null'.toNativeUtf8(allocator: arena), _oRdonly, 0), 'open 0');
      _check(
        _faAddOpen(
          fa,
          1,
          outFile.path.toNativeUtf8(allocator: arena),
          _oWronly | _oCreat | _oTrunc,
          384,
        ),
        'open 1',
      );
      _check(
        _faAddOpen(
          fa,
          2,
          errFile.path.toNativeUtf8(allocator: arena),
          _oWronly | _oCreat | _oTrunc,
          384,
        ),
        'open 2',
      );
      _check(
        _faAddOpen(
          fa,
          3,
          codeFile.path.toNativeUtf8(allocator: arena),
          _oWronly | _oCreat | _oTrunc,
          384,
        ),
        'open 3',
      );
      _check(_attrSetFlags(attr, _posixSpawnCloexecDefault), 'setflags');
      final args = ['/bin/sh', '-c', r'"$@" 3>&-; echo $? >&3', 'sh', executable, ...arguments];
      final argv = arena<Pointer<Utf8>>(args.length + 1);
      for (var i = 0; i < args.length; i++) {
        argv[i] = args[i].toNativeUtf8(allocator: arena);
      }
      argv[args.length] = nullptr;
      final env = [for (final e in environment.entries) '${e.key}=${e.value}'];
      final envp = arena<Pointer<Utf8>>(env.length + 1);
      for (var i = 0; i < env.length; i++) {
        envp[i] = env[i].toNativeUtf8(allocator: arena);
      }
      envp[env.length] = nullptr;
      final pidOut = arena<Int32>();
      final sw = Stopwatch()..start();
      final rc = _posixSpawn(
        pidOut,
        '/bin/sh'.toNativeUtf8(allocator: arena),
        fa,
        attr,
        argv,
        envp,
      );
      sw.stop();
      if (rc != 0) throw ProcessException(executable, arguments, 'posix_spawn failed', rc);
      return (pidOut.value, sw.elapsedMicroseconds);
    } finally {
      _faDestroy(fa);
      _attrDestroy(attr);
    }
  });
  final (child, spawnMicros) = childPid;
  final status = calloc<Int32>();
  int? code;
  try {
    while (true) {
      final r = _waitpid(child, status, _wnohang);
      if (r == child) {
        final s = status.value;
        code = (s & 0x7f) == 0 ? (s >> 8) & 0xff : -(s & 0x7f);
        break;
      }
      if (r == -1 && _errno().value == _echild) {
        // Reaped by someone else: wait until it is gone.
        while (_kill(child, 0) == 0 || _errno().value != _esrch) {
          await Future<void>.delayed(poll);
        }
        break;
      }
      await Future<void>.delayed(poll);
    }
  } finally {
    calloc.free(status);
  }
  final written = int.tryParse((await codeFile.readAsString()).trim());
  await codeFile.delete();
  code = written ?? code;
  final out = await outFile.readAsString();
  final err = await errFile.readAsString();
  await outFile.delete();
  await errFile.delete();
  return SpawnResult(code, out, err, spawnMicros);
}

void _check(int rc, String what) {
  if (rc != 0) throw OSError(what, rc);
}
