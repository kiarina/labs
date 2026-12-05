// Port of ARDY Mini's PortableRandom (web/src/runtime/random.ts,
// Apache-2.0, Copyright (c) 2026 intsuc): Mulberry32 uniforms and Marsaglia
// polar Gaussians, so a seed gives the same noise as the browser runtime.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

const _uint32Range = 0x100000000;
// JavaScript's Number.EPSILON.
const _epsilon = 2.220446049250313e-16;

int _imul(int a, int b) => (a * b) & 0xFFFFFFFF;

int seedToUint32(Object seed) {
  if (seed is int) return seed & 0xFFFFFFFF;
  if (seed is double) return seed.truncate() & 0xFFFFFFFF;
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(seed as String)) {
    hash ^= byte;
    hash = _imul(hash, 0x01000193);
  }
  return hash & 0xFFFFFFFF;
}

class PortableRandomState {
  PortableRandomState(this.seed, this.state, this.spareNormal);
  final int seed;
  final int state;
  final double? spareNormal;
}

class PortableRandom {
  PortableRandom(Object seed) : seed = seedToUint32(seed) {
    _state = this.seed;
  }

  final int seed;
  late int _state;
  double? _spareNormal;

  PortableRandomState snapshot() => PortableRandomState(seed, _state, _spareNormal);

  void restore(PortableRandomState snapshot) {
    if (snapshot.seed != seed || snapshot.state < 0 || snapshot.state >= _uint32Range) {
      throw ArgumentError('Portable random snapshot is invalid');
    }
    _state = snapshot.state;
    _spareNormal = snapshot.spareNormal;
  }

  int nextUint32() {
    _state = (_state + 0x6d2b79f5) & 0xFFFFFFFF;
    var value = _state;
    value = _imul(value ^ (value >>> 15), value | 1);
    value ^= (value + _imul(value ^ (value >>> 7), value | 61)) & 0xFFFFFFFF;
    return (value ^ (value >>> 14)) & 0xFFFFFFFF;
  }

  double nextFloat() => (nextUint32() + 1) / (_uint32Range + 1);

  double nextNormal() {
    final spare = _spareNormal;
    if (spare != null) {
      _spareNormal = null;
      return spare;
    }
    double x, y, radiusSquared;
    do {
      x = 2 * nextFloat() - 1;
      y = 2 * nextFloat() - 1;
      radiusSquared = x * x + y * y;
    } while (radiusSquared <= _epsilon || radiusSquared >= 1);
    final scale = math.sqrt((-2 * math.log(radiusSquared)) / radiusSquared);
    _spareNormal = y * scale;
    return x * scale;
  }

  /// Writing into a Float32List rounds to float32, like Math.fround.
  void fillNormal(Float32List target, [int start = 0, int? end]) {
    final stop = end ?? target.length;
    for (var i = start; i < stop; i++) {
      target[i] = nextNormal();
    }
  }
}
