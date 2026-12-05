import 'dart:typed_data';

import 'package:ardy_native/ardy_native.dart';
import 'package:test/test.dart';

// Expected values were printed by ARDY Mini's random.ts (reference/src) under
// Node 22.
void main() {
  test('PortableRandom matches the TypeScript generator', () {
    final r = PortableRandom(42);
    expect([r.nextUint32(), r.nextUint32(), r.nextUint32()],
        [2581720956, 1925393290, 3661312704]);
    final normals = Float32List(7);
    r.fillNormal(normals);
    expect(normals.toList(), [
      0.5150480270385742,
      -0.9867581725120544,
      0.2062276154756546,
      -1.75863778591156,
      0.32834991812705994,
      0.9619936943054199,
      -0.18235813081264496,
    ]);
  });

  test('string and negative seeds hash like the TypeScript', () {
    expect(seedToUint32('hello'), 1335831723);
    expect(seedToUint32(-5), 4294967291);
  });
}
