import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_printing/pos_printing.dart';

void main() {
  test('packs MSB-first monochrome rows and pads right with white', () {
    final pixels = Uint8List.fromList(List<int>.generate(9 * 4, (_) => 255));
    for (final x in [0, 7, 8]) {
      pixels.setRange(x * 4, x * 4 + 4, [0, 0, 0, 255]);
    }
    pixels.setRange(4, 8, [0, 0, 0, 0]); // transparent = white
    final result = encodeLegacyRaster(rgba: pixels, width: 9, height: 1);
    expect(result, hasLength(1));
    expect(result.single, [0x1d, 0x76, 0x30, 0, 2, 0, 1, 0, 0x81, 0x80]);
  });

  test('bounds band height and writes exact header/data length', () {
    final rgba = Uint8List.fromList([0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255]);
    final result = encodeLegacyRaster(
      rgba: rgba,
      width: 1,
      height: 3,
      maxBandRows: 2,
    );
    expect(result, hasLength(2));
    expect(result[0], [0x1d, 0x76, 0x30, 0, 1, 0, 2, 0, 0x80, 0x80]);
    expect(result[1], [0x1d, 0x76, 0x30, 0, 1, 0, 1, 0, 0x80]);
  });

  test('rejects invalid pixels and unsupported oversized image', () {
    expect(
      () => encodeLegacyRaster(rgba: Uint8List(0), width: 8, height: 1),
      throwsArgumentError,
    );
    expect(
      () => encodeLegacyRaster(rgba: Uint8List(0), width: 577, height: 1),
      throwsRangeError,
    );
    expect(
      () => encodeLegacyRaster(
        rgba: Uint8List(4),
        width: 1,
        height: 1,
        maxBandRows: 129,
      ),
      throwsRangeError,
    );
  });
}
