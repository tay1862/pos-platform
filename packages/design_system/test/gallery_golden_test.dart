import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gallery_test.dart' show chooseEnglish, showGallery;
import 'review_test.dart' show closeSheet, selectRole, showSettings, tapLabel;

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
  testWidgets('Staff receipt denial and granted history', (tester) async {
    await showGallery(tester, const Size(390, 844));
    await chooseEnglish(tester);
    await tapLabel(tester, 'More');
    await tapLabel(tester, 'Preview denied receipt access');
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/staff-receipts-denied-en.png'),
    );
    await closeSheet(tester);
    await showSettings(tester);
    await tapLabel(tester, 'Grant sample receipt access');
    await closeSheet(tester);
    await tapLabel(tester, 'Receipts');
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/staff-receipts-granted-en.png'),
    );
  }, skip: !Platform.isLinux);

  testWidgets('Owner auth and finance/printing review screens', (tester) async {
    await showGallery(tester, const Size(390, 844));
    await chooseEnglish(tester);
    await tapLabel(tester, 'More');
    await tapLabel(tester, 'Owner sign-in');
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/owner-sign-in-en.png'),
    );
    await closeSheet(tester);
    await selectRole(tester, 'Owner');
    await tapLabel(tester, 'Reports');
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/owner-reports-en.png'),
    );
    await tapLabel(tester, 'More');
    await tapLabel(tester, 'Full refund');
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/owner-refund-en.png'),
    );
    await closeSheet(tester);
    await tapLabel(tester, 'Print queue');
    await tapLabel(tester, 'Unknown');
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/owner-print-queue-en.png'),
    );
  }, skip: !Platform.isLinux);

  testWidgets('Back Office import mapping from management', (tester) async {
    await showGallery(tester, const Size(1440, 900), backOffice: true);
    await chooseEnglish(tester);
    await tapLabel(tester, 'Management');
    await tapLabel(tester, 'Import and export');
    await tapLabel(tester, 'Load sample CSV');
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/backoffice-import-mapping-en.png'),
    );
  }, skip: !Platform.isLinux);
  testWidgets('Back Office desktop product detail drawer', (tester) async {
    await showGallery(tester, const Size(1440, 900), backOffice: true);
    await chooseEnglish(tester);
    await tapLabel(tester, 'Catalog');
    await tapLabel(tester, 'Cafe');
    await tapLabel(tester, 'Iced Lao coffee');
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/menu/CF01.jpg', package: 'pos_design_system'),
        tester.element(find.byType(Navigator)),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(Navigator),
      matchesGoldenFile('goldens/backoffice-product-drawer-en.png'),
    );
  }, skip: !Platform.isLinux);
}
