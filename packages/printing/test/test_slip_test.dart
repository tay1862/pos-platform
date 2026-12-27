import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_printing/pos_printing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    for (final name in ['NotoSansLao', 'NotoSansThai', 'Inter']) {
      final loader = FontLoader('packages/pos_design_system/$name')
        ..addFont(
          rootBundle.load('packages/pos_design_system/assets/fonts/$name.ttf'),
        );
      await loader.load();
    }
  });

  test(
    'renders labelled multilingual slip fixture at candidate widths',
    () async {
      for (final width in [384, 512, 576]) {
        final slip = await renderTestSlip(
          widthDots: width,
          runId: 'CI',
          sequence: 1,
        );
        expect(slip.testId, 'FND04-CI-01');
        expect(slip.width, width);
        expect(slip.height, inInclusiveRange(1, 2048));
        expect(slip.rgba.length, width * slip.height * 4);
        expect(slip.png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
        expect(slip.rgba.any((value) => value < 128), isTrue);
        final candidate = encodeLegacyRaster(
          rgba: slip.rgba,
          width: slip.width,
          height: slip.height,
        );
        expect(candidate, isNotEmpty);
        expect(candidate.first[4], width ~/ 8);
        final output = Platform.environment['POS_PRINTER_FIXTURE_OUTPUT'];
        if (output != null) {
          await Directory(output).create(recursive: true);
          await File('$output/FND04-TEST-$width.png').writeAsBytes(slip.png);
        }
      }
    },
  );

  test('validates test-only slip identity and sequence', () async {
    await expectLater(
      renderTestSlip(widthDots: 576, runId: 'invalid name', sequence: 1),
      throwsArgumentError,
    );
    await expectLater(
      renderTestSlip(widthDots: 576, runId: 'CI', sequence: 11),
      throwsRangeError,
    );
    await expectLater(
      renderTestSlip(widthDots: 640, runId: 'CI', sequence: 1),
      throwsArgumentError,
    );
  });
}
