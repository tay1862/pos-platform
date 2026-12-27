import 'dart:typed_data';

/// Offline candidate encoder for a device independently proven to support
/// legacy ESC/POS GS v 0. This is not a printer driver, status protocol, or
/// claim that a particular M804 supports the command.
///
/// The source is premultiplied RGBA as returned by Flutter rawRgba. Alpha is
/// composited onto white. Rows are MSB-first, with white right-side padding.
/// Banded output bounds the size of each generated command; hardware buffer
/// size/flow control still require qualification. No init, cut or drawer
/// commands are appended.
List<Uint8List> encodeLegacyRaster({
  required Uint8List rgba,
  required int width,
  required int height,
  int maxBandRows = 128,
  int blackThreshold = 160,
}) {
  if (width < 1 || width > 576 || height < 1 || height > 2048) {
    throw RangeError('Unexpected diagnostic raster dimensions');
  }
  if (maxBandRows < 1 || maxBandRows > 128) {
    throw RangeError.range(maxBandRows, 1, 128);
  }
  if (blackThreshold < 0 || blackThreshold > 255) {
    throw RangeError.range(blackThreshold, 0, 255);
  }
  if (rgba.length != width * height * 4) {
    throw ArgumentError('RGBA length does not match dimensions');
  }

  final rowBytes = (width + 7) ~/ 8;
  final bands = <Uint8List>[];
  for (var offset = 0; offset < height; offset += maxBandRows) {
    final remaining = height - offset;
    final rows = remaining < maxBandRows ? remaining : maxBandRows;
    final band = Uint8List(8 + rowBytes * rows);
    // GS v 0, normal scale, width in bytes, height in dots, little endian.
    band.setAll(0, [
      0x1d,
      0x76,
      0x30,
      0x00,
      rowBytes & 0xff,
      (rowBytes >> 8) & 0xff,
      rows & 0xff,
      (rows >> 8) & 0xff,
    ]);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < width; x++) {
        final pixel = ((offset + y) * width + x) * 4;
        final white = 255 - rgba[pixel + 3];
        final r = (rgba[pixel] + white).clamp(0, 255);
        final g = (rgba[pixel + 1] + white).clamp(0, 255);
        final b = (rgba[pixel + 2] + white).clamp(0, 255);
        final luma = (299 * r + 587 * g + 114 * b) ~/ 1000;
        if (luma < blackThreshold) {
          band[8 + y * rowBytes + x ~/ 8] |= 0x80 >> (x % 8);
        }
      }
    }
    bands.add(band);
  }
  return List.unmodifiable(bands);
}
