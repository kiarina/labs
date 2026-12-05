// The engine needs only "run a graph on named tensors". Backends hide which
// Dart binding of ONNX Runtime does it.

import 'dart:typed_data';

import 'package:fonnx/src/ort_session_graph.dart';

class Tensor {
  Tensor.float(Float32List this.floats, this.shape) : ints = null;
  Tensor.int64(Int64List this.ints, this.shape) : floats = null;
  final Float32List? floats;
  final Int64List? ints;
  final List<int> shape;
}

/// Output data. Float tensors come back as Float32List, bool tensors as
/// Uint8List (one byte per element, 0 or 1).
abstract class GraphRunner {
  Map<String, TypedData> run(Map<String, Tensor> inputs, Map<String, OutputKind> outputs);
  void close();
}

enum OutputKind { float32, boolean }

abstract class Backend {
  String get name;
  GraphRunner open(String modelPath);
}

/// fonnx 1.2.1: pure-Dart FFI to its pinned ONNX Runtime, CPU execution
/// provider (fonnx does not expose provider selection).
class FonnxBackend implements Backend {
  @override
  String get name => 'fonnx';

  @override
  GraphRunner open(String modelPath) => _FonnxRunner(OrtSessionGraph(modelPath));
}

class _FonnxRunner implements GraphRunner {
  _FonnxRunner(this._graph);
  final OrtSessionGraph _graph;

  @override
  Map<String, TypedData> run(Map<String, Tensor> inputs, Map<String, OutputKind> outputs) {
    final owned = <OwnedOrtValue>[];
    try {
      final names = <String>[];
      for (final entry in inputs.entries) {
        names.add(entry.key);
        final t = entry.value;
        owned.add(t.floats != null
            ? _graph.floatTensor(t.floats!, t.shape)
            : _graph.int64Tensor(t.ints!, t.shape));
      }
      final outputNames = outputs.keys.toList();
      final values = _graph.run(
        inputNames: names,
        inputValues: [for (final o in owned) o.value],
        outputNames: outputNames,
      );
      final result = <String, TypedData>{};
      for (var i = 0; i < outputNames.length; i++) {
        final view = _graph.floatData(values[i]);
        result[outputNames[i]] = switch (outputs[outputNames[i]]!) {
          OutputKind.float32 => Float32List.fromList(view),
          // floatData views the buffer as floats; a bool tensor has one byte
          // per element, so the first `length` bytes are the data.
          OutputKind.boolean =>
            Uint8List.fromList(view.buffer.asUint8List(view.offsetInBytes, view.length)),
        };
        _graph.releaseValue(values[i]);
      }
      return result;
    } finally {
      for (final o in owned) {
        o.release();
      }
    }
  }

  @override
  void close() => _graph.close();
}
