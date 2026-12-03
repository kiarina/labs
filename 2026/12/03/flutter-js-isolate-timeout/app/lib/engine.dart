import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_js/flutter_js.dart' as fjs;
import 'package:flutter_js/javascriptcore/jscore_runtime.dart' as fjsc;
import 'package:qjs/qjs.dart' as qjs;

/// What the scripts see. One small `sg` with a state copy inside JavaScript;
/// every change goes out through `__host(json)`, one way.
const prelude = r'''
var __sg = { state: {}, handlers: {}, timers: [], nextTimer: 1 };
var sg = {
  get: function (k) { return __sg.state[k]; },
  set: function (k, v) { __sg.state[k] = v; __host(JSON.stringify(['set', k, v])); },
  on: function (name, fn) { __sg.handlers[name] = fn; },
  every: function (ms, fn) {
    var id = __sg.nextTimer++;
    __sg.timers.push({ id: id, ms: ms, next: -1, fn: fn });
    return id;
  },
  ask: function (q) { return __host(JSON.stringify(['ask', q])); }
};
__sg.event = function (name, value) {
  var h = __sg.handlers[name];
  if (h) { h(value); return true; }
  return false;
};
__sg.tick = function (now) {
  for (var i = 0; i < __sg.timers.length; i++) {
    var t = __sg.timers[i];
    if (t.next < 0) t.next = now + t.ms;
    if (now >= t.next) { t.next = now + t.ms; t.fn(); }
  }
};
''';

class EvalOutcome {
  EvalOutcome(this.ok, this.text);
  final bool ok;
  final String text;
}

/// The same small surface over both engines.
abstract class ScriptEngine {
  static ScriptEngine create(
    String kind, {
    required Object? Function(List<dynamic> msg) onHost,
    int memoryLimit = 0,
    int quickJsTimeoutMs = 0,
  }) {
    switch (kind) {
      case 'flutter_js':
        return FlutterJsEngine(onHost, quickJsTimeoutMs: quickJsTimeoutMs);
      case 'qjs':
        return QjsEngine(onHost, memoryLimit: memoryLimit);
    }
    throw ArgumentError(kind);
  }

  /// Human-readable engine name ("JavaScriptCore", "QuickJS").
  String get backend;

  /// The limit for the next [eval] only. Null clears it.
  void setLimit(Duration? limit);

  EvalOutcome eval(String code);

  /// Runs the queued Promise jobs.
  void pump();

  /// Something another isolate can use to interrupt this engine, or null.
  Object? get interruptHandle;

  void dispose();
}

// ---------------------------------------------------------------------------
// flutter_js 0.8.7: JavaScriptCore on macOS/iOS, QuickJS on Android/Windows/Linux
// ---------------------------------------------------------------------------

typedef _SetLimitC =
    Void Function(Pointer<Void>, Double, Pointer<Void>, Pointer<Void>);
typedef _SetLimitDart =
    void Function(Pointer<Void>, double, Pointer<Void>, Pointer<Void>);
typedef _ClearLimitC = Void Function(Pointer<Void>);
typedef _ClearLimitDart = void Function(Pointer<Void>);
typedef _GetGroupC = Pointer<Void> Function(Pointer<Void>);

/// `JSContextGroupSetExecutionTimeLimit` is declared in JavaScriptCore's
/// `JSContextRefPrivate.h`. The symbol is exported from the system framework,
/// but flutter_js does not bind it, so it is looked up here.
class JscTimeLimit {
  JscTimeLimit._(this._set, this._clear, this._getGroup);

  final _SetLimitDart _set;
  final _ClearLimitDart _clear;
  final Pointer<Void> Function(Pointer<Void>) _getGroup;

  static JscTimeLimit? _instance;
  static String? lookupError;

  static JscTimeLimit? get instance {
    if (_instance != null || lookupError != null) return _instance;
    try {
      final lib = DynamicLibrary.open(
        '/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore',
      );
      _instance = JscTimeLimit._(
        lib.lookupFunction<_SetLimitC, _SetLimitDart>(
          'JSContextGroupSetExecutionTimeLimit',
        ),
        lib.lookupFunction<_ClearLimitC, _ClearLimitDart>(
          'JSContextGroupClearExecutionTimeLimit',
        ),
        lib.lookupFunction<_GetGroupC, _GetGroupC>('JSContextGetGroup'),
      );
    } catch (e) {
      lookupError = '$e';
    }
    return _instance;
  }

  Pointer<Void> groupOf(Pointer ctx) => _getGroup(ctx.cast());
  void set(Pointer<Void> group, double seconds) =>
      _set(group, seconds, nullptr, nullptr);
  void clear(Pointer<Void> group) => _clear(group);
}

class FlutterJsEngine extends ScriptEngine {
  FlutterJsEngine(this._onHost, {int quickJsTimeoutMs = 0}) {
    if (Platform.isMacOS || Platform.isIOS) {
      final rt = fjs.getJavascriptRuntime(xhr: false);
      _rt = rt;
      backend = 'JavaScriptCore';
      final jsc = JscTimeLimit.instance;
      if (jsc != null) {
        _group = jsc.groupOf((rt as fjsc.JavascriptCoreRuntime).context.pointer);
      }
    } else {
      // getJavascriptRuntime() does not pass `timeout` on; the QuickJS
      // runtime takes it only at construction (milliseconds, 0 = none).
      final rt = fjs.QuickJsRuntime2(
        timeout: quickJsTimeoutMs > 0 ? quickJsTimeoutMs : null,
      );
      rt.enableHandlePromises();
      _rt = rt;
      backend = 'QuickJS (flutter_js bridge)';
    }
    _rt.onMessage('sg', (dynamic args) => _onHost(args as List<dynamic>));
    // flutter_js decodes the message itself, so hand it a string.
    _rt.evaluate("function __host(s) { return sendMessage('sg', s); }");
    final r = _rt.evaluate(prelude);
    if (r.isError) throw StateError('prelude: ${r.stringResult}');
  }

  final Object? Function(List<dynamic>) _onHost;
  late final fjs.JavascriptRuntime _rt;
  Pointer<Void>? _group;

  @override
  late final String backend;

  @override
  void setLimit(Duration? limit) {
    final group = _group;
    if (group == null) return;
    final jsc = JscTimeLimit.instance!;
    if (limit == null) {
      jsc.clear(group);
    } else {
      jsc.set(group, limit.inMicroseconds / 1e6);
    }
  }

  @override
  EvalOutcome eval(String code) {
    final r = _rt.evaluate(code);
    return EvalOutcome(!r.isError, r.stringResult);
  }

  @override
  void pump() => _rt.executePendingJob();

  /// The context group's address: used only to see what happens when another
  /// isolate sets the time limit on a group that is busy.
  @override
  Object? get interruptHandle => _group?.address;

  @override
  void dispose() => _rt.dispose();
}

// ---------------------------------------------------------------------------
// qjs 0.2.3: QuickJS-ng through dart:ffi and a build hook, the same on every OS
// ---------------------------------------------------------------------------

class QjsEngine extends ScriptEngine {
  QjsEngine(this._onHost, {int memoryLimit = 0}) {
    _rt = qjs.JSRuntime.create(
      qjs.JSRuntimeConfig(
        memoryLimit: memoryLimit,
        // 0 keeps QuickJS's default. --dart-define=QJS_STACK=bytes sets one.
        maxStackSize: const int.fromEnvironment('QJS_STACK'),
        microtaskQueue: true,
      ),
    );
    _rt.global['__host'] = qjs.JSFunction.createFromHostFunction(_rt, (
      rt,
      thisValue,
      args,
    ) {
      final r = _onHost(jsonDecode(args[0].asDartString) as List<dynamic>);
      if (r == null) return qjs.JSValue.undefined(rt);
      if (r is num) return qjs.JSValue.number(rt, r.toDouble());
      if (r is bool) return qjs.JSValue.boolean(rt, r);
      return qjs.JSValue.string(rt, '$r');
    }, name: '__host', length: 1).asValue;
    _rt.evaluateJavascript(prelude);
  }

  final Object? Function(List<dynamic>) _onHost;
  late final qjs.JSRuntime _rt;

  @override
  String get backend => 'QuickJS-ng (qjs)';

  @override
  void setLimit(Duration? limit) {
    if (limit == null) {
      _rt.clearDeadline();
    } else {
      _rt.setDeadline(limit);
    }
  }

  @override
  EvalOutcome eval(String code) {
    try {
      final v = _rt.evaluateJavascript(code);
      final text = v.isString
          ? v.asDartString
          : v.isNumber
          ? _num(v.asNumber)
          : v.isBoolean
          ? '${v.asBoolean}'
          : v.isUndefined
          ? 'undefined'
          : v.isNull
          ? 'null'
          : '[object]';
      return EvalOutcome(true, text);
    } on qjs.JSException catch (e) {
      return EvalOutcome(false, 'ERROR: $e');
    }
  }

  static String _num(double d) =>
      d == d.truncateToDouble() && d.abs() < 1e15 ? '${d.toInt()}' : '$d';

  @override
  void pump() {
    try {
      _rt.drainMicrotasks();
    } on qjs.JSException catch (_) {}
  }

  @override
  Object? get interruptHandle => _rt.interruptHandle;

  @override
  void dispose() => _rt.release();
}
