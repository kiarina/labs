// Port of ARDY Mini's generation session (web/src/runtime/engine.ts,
// Apache-2.0, Copyright (c) 2026 intsuc), without the browser: the same text
// encoding, DDIM loop, recentering, decoding and continuation state.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'backend.dart';
import 'manifest.dart';
import 'random.dart';
import 'tokenizer.dart';
import 'windows.dart';

class Timings {
  double text = 0;
  double denoising = 0;
  double decoding = 0;
  double total = 0;
  Map<String, double> toJson() =>
      {'text': text, 'denoising': denoising, 'decoding': decoding, 'total': total};
}

class MotionChunk {
  MotionChunk({
    required this.prompt,
    required this.startFrame,
    required this.frameCount,
    required this.outputs,
    required this.hybridTokens,
    required this.timings,
  });
  final String prompt;
  final int startFrame;
  final int frameCount;

  /// Decoder outputs cropped to this chunk's frames, by output name
  /// (normalized_motion, posed_joints, local_rotations, global_rotations,
  /// root_positions, foot_contacts, global_root_heading).
  final Map<String, TypedData> outputs;
  final Float32List hybridTokens;
  final Timings timings;
}

class ArdyRuntime {
  ArdyRuntime._(this.manifest, this.tokenizer, this.textEncoder, this.denoiser, this.decoder,
      this.loadMs);

  static ArdyRuntime load(String modelDir, Backend backend) {
    final watch = Stopwatch()..start();
    final manifest = ModelManifest.load(p.join(modelDir, 'model.json'));
    final tokenizer = BertTokenizer.fromFiles(p.join(modelDir, 'tokenizer', 'tokenizer.json'),
        maxLength: manifest.tokenizerMaxLength);
    final loadMs = <String, double>{};
    GraphRunner open(String name) {
      final started = watch.elapsedMicroseconds;
      final runner = backend.open(p.join(modelDir, '$name.onnx'));
      loadMs[name] = (watch.elapsedMicroseconds - started) / 1000;
      return runner;
    }

    final decoder = open('decoder');
    final textEncoder = open('text_encoder');
    final denoiser = open('denoiser');
    return ArdyRuntime._(manifest, tokenizer, textEncoder, denoiser, decoder, loadMs);
  }

  final ModelManifest manifest;
  final BertTokenizer tokenizer;
  final GraphRunner textEncoder;
  final GraphRunner denoiser;
  final GraphRunner decoder;
  final Map<String, double> loadMs;

  ArdySession session({required Object seed}) => ArdySession(this, seed);

  void close() {
    textEncoder.close();
    denoiser.close();
    decoder.close();
  }
}

class _PreparedHistory {
  _PreparedHistory(this.history, this.globalTranslation, this.firstHeadingAngle);
  final Float32List? history;
  final Float32List globalTranslation;
  final double firstHeadingAngle;
}

double _ms(Stopwatch w, int startedUs) => (w.elapsedMicroseconds - startedUs) / 1000;

class ArdySession {
  ArdySession(this._runtime, Object seed) : _random = PortableRandom(seed);

  final ArdyRuntime _runtime;
  PortableRandom _random;
  Float32List _globalHybrid = Float32List(0);
  int _frameCount = 0;
  final Float32List _initialTranslation = Float32List(3);
  double _initialHeading = 0;

  int get frameCount => _frameCount;
  PortableRandomState get randomState => _random.snapshot();
  ModelManifest get _m => _runtime.manifest;

  /// Crop to the last complete four-frame token at or before [frame].
  int branch(int frame) {
    if (frame < 0 || frame > _frameCount) {
      throw RangeError('Branch frame is outside the generated session');
    }
    final d = _m.dimensions;
    final tokens = frame ~/ d.framesPerToken;
    _globalHybrid = Float32List.fromList(_globalHybrid.sublist(0, tokens * d.hybridDim));
    _frameCount = tokens * d.framesPerToken;
    return _frameCount;
  }

  _PreparedHistory _prepareHistory(int requestedFrames) {
    final d = _m.dimensions;
    final r = _m.recenter;
    final fpt = d.framesPerToken;
    final available = math.min(_frameCount ~/ fpt, _globalHybrid.length ~/ d.hybridDim);
    final requested = [d.historyTokens, requestedFrames ~/ fpt, available].reduce(math.min);
    final positionX = r.positionIndices[0];
    final positionY = r.positionIndices[1];
    final positionZ = r.positionIndices[2];
    final headingCos = r.headingIndices[0];
    final headingSin = r.headingIndices[1];
    if (requested == 0) {
      if (available > 0) {
        final lastFrame = available * fpt - 1;
        final offset =
            (lastFrame ~/ fpt) * d.hybridDim + (lastFrame % fpt) * d.rootFeaturesPerFrame;
        double raw(int f) => _globalHybrid[offset + f] * r.rootStd[f] + r.rootMean[f];
        return _PreparedHistory(
          null,
          Float32List.fromList([raw(positionX), _initialTranslation[1], raw(positionZ)]),
          math.atan2(raw(headingSin), raw(headingCos)),
        );
      }
      return _PreparedHistory(null, Float32List.fromList(_initialTranslation), _initialHeading);
    }

    final firstToken = available - requested;
    final history = Float32List.fromList(
        _globalHybrid.sublist(firstToken * d.hybridDim, available * d.hybridDim));
    int rootOffset(int frame, int f) =>
        (frame ~/ fpt) * d.hybridDim + (frame % fpt) * d.rootFeaturesPerFrame + f;
    double rawRoot(int frame, int f) => history[rootOffset(frame, f)] * r.rootStd[f] + r.rootMean[f];
    final historyFrames = requested * fpt;
    final lastFrame = historyFrames - 1;
    final centerX = rawRoot(lastFrame, positionX);
    final centerZ = rawRoot(lastFrame, positionZ);
    final firstCos = rawRoot(0, headingCos);
    final firstSin = rawRoot(0, headingSin);
    for (var frame = 0; frame < historyFrames; frame++) {
      for (final (f, center) in [
        (positionX, centerX),
        (positionY, _initialTranslation[1]),
        (positionZ, centerZ),
      ]) {
        final translated = rawRoot(frame, f) - center;
        history[rootOffset(frame, f)] = (translated - r.rootMean[f]) / r.rootStd[f];
      }
    }
    return _PreparedHistory(
      history,
      Float32List.fromList([centerX, _initialTranslation[1], centerZ]),
      math.atan2(firstSin, firstCos),
    );
  }

  Float32List _encodeText(String prompt) {
    final encoded = _runtime.tokenizer.encode(prompt);
    final i = _m.textEncoder.inputs;
    final name = _m.textEncoder.outputs['textConditions']!;
    final out = _runtime.textEncoder.run({
      i['inputIds']!: Tensor.int64(encoded.inputIds, [1, encoded.length]),
      i['attentionMask']!: Tensor.int64(encoded.attentionMask, [1, encoded.length]),
      i['tokenTypeIds']!: Tensor.int64(encoded.tokenTypeIds, [1, encoded.length]),
    }, {
      name: OutputKind.float32
    });
    final conditions = out[name] as Float32List;
    if (conditions.length != _m.dimensions.textConditionDim) {
      throw StateError('text_conditions has ${conditions.length} elements');
    }
    return conditions;
  }

  void _denoise(ArWindow window, Float32List text, _PreparedHistory prepared, double cfgWeight) {
    final d = _m.dimensions;
    final i = _m.denoiser.inputs;
    final predName = _m.denoiser.outputs['predX0']!;
    final start = window.generationTokenOffset * d.hybridDim;
    final end = (window.generationTokenOffset + window.generationTokens) * d.hybridDim;
    final timestep = Int64List(1);
    final feeds = {
      i['cfgWeight']!: Tensor.float(Float32List.fromList([cfgWeight]), [1]),
      i['x']!: Tensor.float(window.x, [1, d.maxTokens, d.hybridDim]),
      i['historyLength']!: Tensor.int64(Int64List.fromList([window.historyFrames]), [1]),
      i['generationLength']!: Tensor.int64(Int64List.fromList([window.generationFrames]), [1]),
      i['historyMask']!: Tensor.float(window.historyMask, [1, d.maxFrames]),
      i['generationMask']!: Tensor.float(window.generationMask, [1, d.maxFrames]),
      i['historyTokenMask']!: Tensor.float(window.historyTokenMask, [1, d.maxTokens]),
      i['generationTokenMask']!: Tensor.float(window.generationTokenMask, [1, d.maxTokens]),
      i['textConditions']!: Tensor.float(text, [1, 1, d.textConditionDim]),
      i['timestep']!: Tensor.int64(timestep, [1]),
      i['firstHeadingAngle']!: Tensor.float(Float32List.fromList([prepared.firstHeadingAngle]), [1]),
    };
    for (var index = 0; index < _m.diffusion.timesteps.length; index++) {
      final step = ddimStepForIndex(_m.diffusion, index);
      timestep[0] = step.timestep;
      final pred = _runtime.denoiser.run(feeds, {predName: OutputKind.float32})[predName]
          as Float32List;
      applyDdimStepInPlace(window.x, pred, step, start, end);
    }
  }

  Map<String, TypedData> _decode(Float32List hybrid, int validTokens, Float32List translation) {
    final d = _m.dimensions;
    final i = _m.decoder.inputs;
    final o = _m.decoder.outputs;
    return _runtime.decoder.run({
      i['hybridTokens']!: Tensor.float(hybrid, [1, d.maxTokens, d.hybridDim]),
      i['motionPadMask']!: Tensor.float(createMotionPadMask(d, validTokens), [1, d.maxFrames]),
      i['globalTranslation']!: Tensor.float(translation, [1, 3]),
    }, {
      for (final entry in o.entries)
        entry.value: entry.key == 'footContacts' ? OutputKind.boolean : OutputKind.float32,
    });
  }

  Float32List _globalHybridTokens(Float32List decodedMotion, Float32List decoderHybrid,
      int generatedFrameOffset, int generationTokenOffset, int tokenCount) {
    final d = _m.dimensions;
    final result = Float32List(tokenCount * d.hybridDim);
    for (var token = 0; token < tokenCount; token++) {
      final dst = token * d.hybridDim;
      final src = (generationTokenOffset + token) * d.hybridDim;
      for (var f = 0; f < d.framesPerToken; f++) {
        final sourceFrame = generatedFrameOffset + token * d.framesPerToken + f;
        final sourceMotion = sourceFrame * d.motionDim;
        result.setRange(dst + f * d.rootFeaturesPerFrame,
            dst + (f + 1) * d.rootFeaturesPerFrame, decodedMotion, sourceMotion);
      }
      result.setRange(dst + d.nframeRootDim, dst + d.hybridDim, decoderHybrid, src + d.nframeRootDim);
    }
    return result;
  }

  /// Generates [durationFrames] frames for [prompt], continuing this session.
  List<MotionChunk> generate(String prompt, int durationFrames,
      {double? cfgWeight, int? historyFrames, void Function(MotionChunk)? onChunk}) {
    if (prompt.trim().isEmpty) throw ArgumentError('Prompt must not be empty');
    final d = _m.dimensions;
    if (durationFrames <= 0 || durationFrames > _m.maxGenerationFrames) {
      throw RangeError('Session generation must be 1–${_m.maxGenerationFrames} frames');
    }
    final cfg = cfgWeight ?? _m.defaultCfgWeight;
    final requestedHistory = historyFrames ?? d.historyFrames;
    if (_frameCount % d.framesPerToken != 0) branch(_frameCount);

    final watch = Stopwatch()..start();
    final windowCount = (durationFrames / d.generationFrames).ceil();
    var started = watch.elapsedMicroseconds;
    final text = _encodeText(prompt);
    final textMs = _ms(watch, started);
    final chunks = <MotionChunk>[];
    var written = 0;
    var denoisingMs = 0.0;
    for (var w = 0; w < windowCount; w++) {
      final prepared = _prepareHistory(requestedHistory);
      final window = createArWindow(d, _random, prepared.history);
      started = watch.elapsedMicroseconds;
      _denoise(window, text, prepared, cfg);
      denoisingMs += _ms(watch, started);

      final validTokens = window.historyTokens + window.generationTokens;
      final decoderHybrid = Float32List(d.maxTokens * d.hybridDim)
        ..setRange(0, validTokens * d.hybridDim, window.x);
      final recentered = recenterAndRequantize(decoderHybrid, validTokens, d, _m.recenter,
          _m.quantization, prepared.globalTranslation, math.max(0, validTokens - d.historyTokens));
      started = watch.elapsedMicroseconds;
      final decoded = _decode(decoderHybrid, validTokens, recentered.globalTranslation);
      final decodingMs = _ms(watch, started);

      final frames = math.min(d.generationFrames, durationFrames - written);
      final offset = window.historyFrames;
      final tokens = (frames / d.framesPerToken).ceil();
      final motionName = _m.decoder.outputs['normalizedMotion']!;
      final hybridTokens = _globalHybridTokens(decoded[motionName] as Float32List, decoderHybrid,
          offset, window.generationTokenOffset, tokens);
      _globalHybrid = Float32List(_globalHybrid.length + hybridTokens.length)
        ..setAll(0, _globalHybrid)
        ..setAll(_globalHybrid.length, hybridTokens);

      final cropped = <String, TypedData>{};
      for (final entry in decoded.entries) {
        final data = entry.value;
        final total = data is Float32List ? data.length : (data as Uint8List).length;
        final stride = total ~/ d.maxFrames;
        cropped[entry.key] = data is Float32List
            ? Float32List.fromList(data.sublist(offset * stride, (offset + frames) * stride))
            : Uint8List.fromList(
                (data as Uint8List).sublist(offset * stride, (offset + frames) * stride));
      }
      final timings = Timings()
        ..text = w == 0 ? textMs : 0
        ..denoising = denoisingMs
        ..decoding = decodingMs;
      final chunk = MotionChunk(
        prompt: prompt,
        startFrame: _frameCount,
        frameCount: frames,
        outputs: cropped,
        hybridTokens: hybridTokens,
        timings: timings,
      );
      _frameCount += frames;
      written += frames;
      timings.total = watch.elapsedMicroseconds / 1000;
      chunks.add(chunk);
      onChunk?.call(chunk);
    }
    return chunks;
  }
}
