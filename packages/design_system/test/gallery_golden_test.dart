import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gallery_test.dart' show showGallery;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final manifest = jsonDecode(
      await rootBundle.loadString('FontManifest.json'),
    ) as List<dynamic>;
    for (final entry in manifest.cast<Map<String, dynamic>>()) {
      final family = entry['family'] as String;
      final loader = FontLoader(
        ['Inter', 'NotoSansLao', 'NotoSansThai'].contains(family)
            ? 'packages/pos_design_system/$family'
            : family,
      );
      for (final font
          in (entry['fonts'] as List<dynamic>).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(font['asset'] as String));
      }
      await loader.load();
    }
  });

  testWidgets('Lao phone gallery', (tester) async {
    await showGallery(tester, const Size(390, 844));
    await tester.runAsync(() async {
      final context = tester.element(find.byType(Navigator));
      await Future.wait([
        for (final sku in ['FD01', 'CF01', 'BR01', 'FD02', 'FD03', 'BR02'])
          precacheImage(
            AssetImage('assets/menu/$sku.jpg', package: 'pos_design_system'),
            context,
          ),
      ]);
    });
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/sell-lo-phone.png'),
    );
  }, skip: !Platform.isLinux);

  testWidgets('Lao desktop Back Office gallery', (tester) async {
    await showGallery(tester, const Size(1440, 900), backOffice: true);
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/backoffice-lo-desktop.png'),
    );
  }, skip: !Platform.isLinux);

  testWidgets('Lao desktop catalog headings use localized typography', (
    tester,
  ) async {
    await showGallery(tester, const Size(1440, 900), backOffice: true);
    await tester.tap(find.text('ເມນູ'));
    await tester.pumpAndSettle();
    expect(find.text('ສິນຄ້າ'), findsOneWidget);
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/catalog-lo-desktop.png'),
    );
  }, skip: !Platform.isLinux);
}
