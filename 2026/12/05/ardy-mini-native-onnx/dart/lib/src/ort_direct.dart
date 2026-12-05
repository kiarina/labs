// A minimal binding to the ONNX Runtime C API that, unlike fonnx, lets the
// caller pick the library file, the API version and the execution provider.
// It reuses fonnx's generated struct layouts (package:fonnx/onnx/
// ort_ffi_bindings.dart); the OrtApi struct only grows at the end, so an
// older runtime is reached by asking GetApi for its own version.
//
// Providers: 'cpu', and 'dml' (DirectML, Windows; needs the DirectML build of
// onnxruntime.dll and DirectML.dll next to it).

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:fonnx/onnx/ort_ffi_bindings.dart' hide calloc, free, malloc;

import 'backend.dart';

typedef _GetApiBaseNative = Pointer<OrtApiBase> Function();
typedef _GetVersionNative = Pointer<Char> Function();
typedef _AppendDmlNative = Pointer<OrtStatus> Function(Pointer<OrtSessionOptions>, Int32);
typedef _AppendDml = Pointer<OrtStatus> Function(Pointer<OrtSessionOptions>, int);

const _ortSequential = 0;
const _ortLoggingWarning = 2;
const _ortArenaAllocator = 1;
const _ortMemTypeDefault = 0;
const _onnxFloat = 1;
const _onnxInt64 = 7;

class OrtDirectBackend implements Backend {
  OrtDirectBackend({required String libraryPath, required this.provider, required int apiVersion})
      : _lib = DynamicLibrary.open(libraryPath) {
    final base = _lib.lookupFunction<_GetApiBaseNative, _GetApiBaseNative>('OrtGetApiBase')();
    version = base.ref.GetVersionString.asFunction<_GetVersionNative>()()
        .cast<Utf8>()
        .toDartString();
    final api = base.ref.GetApi.asFunction<Pointer<OrtApi> Function(int)>()(apiVersion);
    if (api == nullptr) {
      throw StateError('ONNX Runtime $version does not offer API version $apiVersion');
    }
    _api = api.ref;
    final env = calloc<Pointer<OrtEnv>>();
    _check(_api.CreateEnv.asFunction<
        Pointer<OrtStatus> Function(int, Pointer<Char>, Pointer<Pointer<OrtEnv>>)>()(
      _ortLoggingWarning,
      'ardy'.toNativeUtf8().cast(),
      env,
    ));
    _env = env.value;
    final memory = calloc<Pointer<OrtMemoryInfo>>();
    _check(_api.CreateCpuMemoryInfo.asFunction<
            Pointer<OrtStatus> Function(int, int, Pointer<Pointer<OrtMemoryInfo>>)>()(
        _ortArenaAllocator, _ortMemTypeDefault, memory));
    _memory = memory.value;
  }

  final DynamicLibrary _lib;
  final String provider;
  late final String version;
  late final OrtApi _api;
  late final Pointer<OrtEnv> _env;
  late final Pointer<OrtMemoryInfo> _memory;

  @override
  String get name => 'ort-direct($provider, $version)';

  void _check(Pointer<OrtStatus> status) {
    if (status == nullptr) return;
    final message = _api.GetErrorMessage.asFunction<Pointer<Char> Function(Pointer<OrtStatus>)>()(
            status)
        .cast<Utf8>()
        .toDartString();
    _api.ReleaseStatus.asFunction<void Function(Pointer<OrtStatus>)>()(status);
    throw StateError('ONNX Runtime: $message');
  }

  @override
  GraphRunner open(String modelPath) {
    final options = calloc<Pointer<OrtSessionOptions>>();
    _check(_api.CreateSessionOptions.asFunction<
        Pointer<OrtStatus> Function(Pointer<Pointer<OrtSessionOptions>>)>()(options));
    if (provider == 'dml') {
      // DirectML requires sequential execution and no memory pattern.
      _check(_api.DisableMemPattern.asFunction<
          Pointer<OrtStatus> Function(Pointer<OrtSessionOptions>)>()(options.value));
      _check(_api.SetSessionExecutionMode.asFunction<
          Pointer<OrtStatus> Function(Pointer<OrtSessionOptions>, int)>()(
        options.value,
        _ortSequential,
      ));
      final appendDml = _lib.lookupFunction<_AppendDmlNative, _AppendDml>(
          'OrtSessionOptionsAppendExecutionProvider_DML');
      _check(appendDml(options.value, 0));
    } else if (provider != 'cpu') {
      throw ArgumentError('unknown provider $provider');
    }
    // ORTCHAR_T is wchar_t on Windows.
    final Pointer<Char> path = Platform.isWindows
        ? modelPath.toNativeUtf16().cast()
        : modelPath.toNativeUtf8().cast();
    final session = calloc<Pointer<OrtSession>>();
    _check(_api.CreateSession.asFunction<
        Pointer<OrtStatus> Function(Pointer<OrtEnv>, Pointer<Char>, Pointer<OrtSessionOptions>,
            Pointer<Pointer<OrtSession>>)>()(_env, path, options.value, session));
    _api.ReleaseSessionOptions.asFunction<void Function(Pointer<OrtSessionOptions>)>()(
        options.value);
    return _DirectRunner(this, session.value);
  }
}

class _DirectRunner implements GraphRunner {
  _DirectRunner(this._b, this._session);
  final OrtDirectBackend _b;
  final Pointer<OrtSession> _session;

  OrtApi get _api => _b._api;

  Pointer<OrtValue> _tensor(Tensor t, List<Pointer<Void>> buffers) {
    final bytes = t.floats != null ? t.floats!.lengthInBytes : t.ints!.lengthInBytes;
    final data = calloc<Uint8>(bytes == 0 ? 1 : bytes);
    data.asTypedList(bytes).setAll(
        0,
        t.floats != null
            ? t.floats!.buffer.asUint8List(t.floats!.offsetInBytes, bytes)
            : t.ints!.buffer.asUint8List(t.ints!.offsetInBytes, bytes));
    buffers.add(data.cast());
    final shape = calloc<Int64>(t.shape.length);
    for (var i = 0; i < t.shape.length; i++) {
      shape[i] = t.shape[i];
    }
    final out = calloc<Pointer<OrtValue>>();
    try {
      _b._check(_api.CreateTensorWithDataAsOrtValue.asFunction<
              Pointer<OrtStatus> Function(Pointer<OrtMemoryInfo>, Pointer<Void>, int,
                  Pointer<Int64>, int, int, Pointer<Pointer<OrtValue>>)>()(
          _b._memory,
          data.cast(),
          bytes,
          shape,
          t.shape.length,
          t.floats != null ? _onnxFloat : _onnxInt64,
          out));
      return out.value;
    } finally {
      calloc.free(shape);
      calloc.free(out);
    }
  }

  void _release(Pointer<OrtValue> v) =>
      _api.ReleaseValue.asFunction<void Function(Pointer<OrtValue>)>()(v);

  @override
  Map<String, TypedData> run(Map<String, Tensor> inputs, Map<String, OutputKind> outputs) {
    final buffers = <Pointer<Void>>[];
    final values = <Pointer<OrtValue>>[];
    final names = <Pointer<Utf8>>[];
    final inputNames = calloc<Pointer<Char>>(inputs.length);
    final inputValues = calloc<Pointer<OrtValue>>(inputs.length);
    final outputNames = calloc<Pointer<Char>>(outputs.length);
    final outputValues = calloc<Pointer<OrtValue>>(outputs.length);
    try {
      var i = 0;
      for (final entry in inputs.entries) {
        final name = entry.key.toNativeUtf8();
        names.add(name);
        inputNames[i] = name.cast();
        final value = _tensor(entry.value, buffers);
        values.add(value);
        inputValues[i] = value;
        i++;
      }
      final keys = outputs.keys.toList();
      for (var o = 0; o < keys.length; o++) {
        final name = keys[o].toNativeUtf8();
        names.add(name);
        outputNames[o] = name.cast();
      }
      _b._check(_api.Run.asFunction<
              Pointer<OrtStatus> Function(
                  Pointer<OrtSession>,
                  Pointer<OrtRunOptions>,
                  Pointer<Pointer<Char>>,
                  Pointer<Pointer<OrtValue>>,
                  int,
                  Pointer<Pointer<Char>>,
                  int,
                  Pointer<Pointer<OrtValue>>)>()(
          _session, nullptr, inputNames, inputValues, inputs.length, outputNames, keys.length,
          outputValues));
      final result = <String, TypedData>{};
      for (var o = 0; o < keys.length; o++) {
        final value = outputValues[o];
        final info = calloc<Pointer<OrtTensorTypeAndShapeInfo>>();
        final count = calloc<Size>();
        final data = calloc<Pointer<Void>>();
        try {
          _b._check(_api.GetTensorTypeAndShape.asFunction<
              Pointer<OrtStatus> Function(
                  Pointer<OrtValue>, Pointer<Pointer<OrtTensorTypeAndShapeInfo>>)>()(value, info));
          _b._check(_api.GetTensorShapeElementCount.asFunction<
              Pointer<OrtStatus> Function(
                  Pointer<OrtTensorTypeAndShapeInfo>, Pointer<Size>)>()(info.value, count));
          _api.ReleaseTensorTypeAndShapeInfo.asFunction<
              void Function(Pointer<OrtTensorTypeAndShapeInfo>)>()(info.value);
          _b._check(_api.GetTensorMutableData.asFunction<
              Pointer<OrtStatus> Function(Pointer<OrtValue>, Pointer<Pointer<Void>>)>()(
              value, data));
          result[keys[o]] = switch (outputs[keys[o]]!) {
            OutputKind.float32 =>
              Float32List.fromList(data.value.cast<Float>().asTypedList(count.value)),
            OutputKind.boolean =>
              Uint8List.fromList(data.value.cast<Uint8>().asTypedList(count.value)),
          };
        } finally {
          calloc.free(info);
          calloc.free(count);
          calloc.free(data);
          _release(value);
        }
      }
      return result;
    } finally {
      values.forEach(_release);
      buffers.forEach(calloc.free);
      names.forEach(malloc.free);
      calloc.free(inputNames);
      calloc.free(inputValues);
      calloc.free(outputNames);
      calloc.free(outputValues);
    }
  }

  @override
  void close() => _api.ReleaseSession.asFunction<void Function(Pointer<OrtSession>)>()(_session);
}
