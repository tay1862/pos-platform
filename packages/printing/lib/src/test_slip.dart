import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Synthetic FND-04 image, always visibly labelled NOT A SALE.
/// Width options are candidate thermal head widths, not a printer setting.
class TestSlipRaster {
  const TestSlipRaster({
    required this.testId,
    required this.width,
    required this.height,
    required this.rgba,
    required this.png,
  });
  final String testId;
  final int width, height;
  final Uint8List rgba, png;
}

Future<TestSlipRaster> renderTestSlip({
  required int widthDots,
  required String runId,
  required int sequence,
  bool copy = false,
}) async {
  if (![384, 512, 576].contains(widthDots)) {
    throw ArgumentError.value(widthDots, 'widthDots');
  }
  if (!RegExp(r'^[A-Z0-9-]{1,20}$').hasMatch(runId)) {
    throw ArgumentError.value(runId, 'runId');
  }
  if (sequence < 1 || sequence > 10) {
    throw RangeError.range(sequence, 1, 10);
  }
  final id = 'FND04-$runId-${sequence.toString().padLeft(2, '0')}';
  final margin = widthDots == 384 ? 12.0 : 16.0;
  final size = widthDots == 384 ? 20.0 : 24.0;
  final text = <String>[
    'KANGHAN VALLEY',
    'TEST ONLY · NOT A SALE',
    if (copy) 'COPY · TEST ONLY',
    id,
    'ທົດລອງການພິມ ບໍ່ແມ່ນການຂາຍ',
    'ປີກໄກ່ປີ້ງ · ເຂົ້າໜຽວ · ກາເຟລາວ',
    'ໝາຍເຫດ: ເພັດນ້ອຍ, ບໍ່ໃສ່ນ້ຳຕານ, ຕົວເລືອກຍາວທີ່ຕ້ອງຂຶ້ນແຖວໃໝ່',
    'ຈຳນວນ 2 × 12,500 ₭',
    'ລວມຕົວຢ່າງ 25,000 ₭',
    'ทดสอบภาษาไทย: ข้าวเหนียว ไก่ย่าง กาแฟเย็น',
    'Long modifier wraps; verify left and right margins.',
    'Inspect all accent marks, digits and kip symbol.',
    '$widthDots dots · sequence $sequence/10',
    'NOT A SALE — TEST ONLY',
  ];
  final painters = <TextPainter>[];
  final spans = <double>[];
  var height = margin;
  try {
    for (var i = 0; i < text.length; i++) {
      final headline = i < 2 || i == text.length - 1;
      final painter =
          TextPainter(
            text: TextSpan(
              text: text[i],
              style: TextStyle(
                color: const ui.Color(0xff000000),
                fontFamily: 'packages/pos_design_system/NotoSansLao',
                fontFamilyFallback: const [
                  'packages/pos_design_system/NotoSansThai',
                  'packages/pos_design_system/Inter',
                ],
                fontSize: headline ? size + 3 : size,
                fontWeight: headline ? ui.FontWeight.w700 : ui.FontWeight.w400,
                height: 1.38,
              ),
            ),
            textDirection: ui.TextDirection.ltr,
            textAlign: headline ? ui.TextAlign.center : ui.TextAlign.left,
          )..layout(
            minWidth: widthDots - 2 * margin,
            maxWidth: widthDots - 2 * margin,
          );
      painters.add(painter);
      spans.add(height);
      height += painter.height.ceilToDouble() + 8;
    }
    final heightDots = (height + margin).ceil();
    if (heightDots > 2048) throw StateError('Diagnostic slip too tall');
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, widthDots.toDouble(), heightDots.toDouble()),
      ui.Paint()..color = const ui.Color(0xffffffff),
    );
    // Edge marks allow the operator to detect a clipped print without guessing
    // the head width; leave a margin so no full-width solid block is sent.
    final edgePaint = ui.Paint()
      ..color = const ui.Color(0xff000000)
      ..strokeWidth = 2;
    canvas.drawLine(
      ui.Offset(margin, margin / 2),
      ui.Offset(widthDots - margin, margin / 2),
      edgePaint,
    );
    for (var i = 0; i < painters.length; i++) {
      painters[i].paint(canvas, ui.Offset(margin, spans[i]));
    }
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(widthDots, heightDots);
      final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (rgba == null || png == null) {
        throw StateError('Raster encoding failed');
      }
      return TestSlipRaster(
        testId: id,
        width: widthDots,
        height: heightDots,
        rgba: Uint8List.fromList(
          rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes),
        ),
        png: Uint8List.fromList(
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        ),
      );
    } finally {
      image?.dispose();
      picture.dispose();
    }
  } finally {
    for (final painter in painters) {
      painter.dispose();
    }
  }
}
