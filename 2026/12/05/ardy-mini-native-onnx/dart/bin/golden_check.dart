// Compares this port with the reference outputs that reference/src/golden.ts
// wrote from ARDY Mini's unmodified TypeScript engine.
//
// Usage: dart run bin/golden_check.dart <model dir> <golden dir> [out.json]
//   ARDY_BACKEND=fonnx (default) | direct; with direct: ORT_LIBRARY=<path>,
//   ORT_PROVIDER=cpu|dml, ORT_API_VERSION=<n>
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ardy_native/ardy_native.dart';
import 'package:path/path.dart' as p;

void main(List<String> args) {
  final modelDir = args[0];
  final goldenDir = args[1];
  final index = jsonDecode(File(p.join(goldenDir, 'index.json')).readAsStringSync())
      as Map<String, dynamic>;
  final report = <String, Object?>{};

  final env = Platform.environment;
  final Backend backend = env['ARDY_BACKEND'] == 'direct'
      ? OrtDirectBackend(
          libraryPath: env['ORT_LIBRARY']!,
          provider: env['ORT_PROVIDER'] ?? 'cpu',
          apiVersion: int.parse(env['ORT_API_VERSION'] ?? '24'),
        )
      : FonnxBackend();
  report['backend'] = backend.name;
  final runtime = ArdyRuntime.load(modelDir, backend);
  report['load_ms'] = runtime.loadMs;

  // Tokenizer: exact ids.
  final tokenizerCases = <Map<String, Object?>>[];
  for (final c in index['tokenizer'] as List) {
    final expected = (c['input_ids'] as List).cast<int>();
    final got = runtime.tokenizer.encode(c['prompt'] as String).inputIds.toList();
    tokenizerCases.add({
      'prompt': c['prompt'],
      'match': const ListEquality().equals(expected, got),
      if (!const ListEquality().equals(expected, got)) ...{'expected': expected, 'got': got},
    });
  }
  report['tokenizer'] = tokenizerCases;

  // Generation: same seed and steps as the reference.
  final runtimeInfo = index['runtime'] as Map<String, dynamic>;
  final session = runtime.session(seed: runtimeInfo['seed'] as int);
  final chunks = <MotionChunk>[];
  for (final step in runtimeInfo['steps'] as List) {
    chunks.addAll(session.generate(step['prompt'] as String, step['durationFrames'] as int));
  }
  final outputNames = {
    'motion': 'normalized_motion',
    'joints': 'posed_joints',
    'local_rotations': 'local_rotations',
    'global_rotations': 'global_rotations',
    'root_positions': 'root_positions',
    'foot_contacts': 'foot_contacts',
    'global_root_heading': 'global_root_heading',
  };
  final comparisons = <String, Object?>{};
  for (var c = 0; c < chunks.length; c++) {
    final chunk = chunks[c];
    final tag = 'chunk$c';
    final mine = <String, TypedData>{
      for (final e in outputNames.entries) e.key: chunk.outputs[e.value]!,
      'hybrid': chunk.hybridTokens,
    };
    for (final entry in mine.entries) {
      final name = '$tag.${entry.key}';
      if (!index.containsKey(name)) continue;
      final bytes = File(p.join(goldenDir, '$name.bin')).readAsBytesSync();
      comparisons[name] = compare(entry.value, bytes);
    }
    comparisons['$tag.timings_ms'] = chunk.timings.toJson();
  }
  report['outputs'] = comparisons;
  final expectedRandom = index['continuation_random'] as Map<String, dynamic>;
  report['random_state_match'] = session.randomState.state == expectedRandom['state'];
  runtime.close();
  final text = const JsonEncoder.withIndent(' ').convert(report);
  if (args.length > 2) {
    File(args[2]).writeAsStringSync(text);
  } else {
    print(text);
  }
}

Map<String, Object?> compare(TypedData mine, Uint8List goldenBytes) {
  if (mine is Uint8List) {
    var differ = 0;
    for (var i = 0; i < mine.length; i++) {
      if (mine[i] != goldenBytes[i]) differ++;
    }
    return {'count': mine.length, 'differing': differ};
  }
  final a = mine as Float32List;
  final b = goldenBytes.buffer.asFloat32List(goldenBytes.offsetInBytes, goldenBytes.length ~/ 4);
  if (a.length != b.length) return {'length_mismatch': [a.length, b.length]};
  var maxAbs = 0.0, sumAbs = 0.0, exact = 0, scale = 0.0;
  for (var i = 0; i < a.length; i++) {
    final diff = (a[i] - b[i]).abs();
    maxAbs = math.max(maxAbs, diff);
    sumAbs += diff;
    scale = math.max(scale, b[i].abs());
    if (a[i] == b[i]) exact++;
  }
  return {
    'count': a.length,
    'bit_exact': exact,
    'max_abs': maxAbs,
    'mean_abs': sumAbs / a.length,
    'max_abs_reference': scale,
  };
}

class ListEquality {
  const ListEquality();
  bool equals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
