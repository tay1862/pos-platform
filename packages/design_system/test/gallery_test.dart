import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_design_system/pos_design_system.dart';

Future<void> showGallery(
  WidgetTester tester,
  Size size, {
  bool backOffice = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(PosGallery(backOffice: backOffice));
  await tester.pumpAndSettle();
}

Future<void> chooseEnglish(WidgetTester tester) async {
  await tester.tap(find.byTooltip('ຕັ້ງຄ່າການສະແດງ'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('English'));
  await tester.pumpAndSettle();
  await tester.tapAt(const Offset(4, 4));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Lao default, Thai and English controls update live', (
    tester,
  ) async {
    await showGallery(tester, const Size(390, 844));
    expect(find.text('ຂາຍ'), findsWidgets);
    expect(find.text('ປີກໄກ່ປີ້ງ'), findsOneWidget);
    await tester.tap(find.byTooltip('ຕັ້ງຄ່າການສະແດງ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ไทย'));
    await tester.pumpAndSettle();
    expect(find.text('ภาษา'), findsOneWidget);
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Search and cart work, and draft survives navigation', (
    tester,
  ) async {
    await showGallery(tester, const Size(390, 844));
    await chooseEnglish(tester);
    await tester.enterText(find.byType(TextField), 'nothing');
    await tester.pumpAndSettle();
    expect(find.text('No products found'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grilled wings'));
    await tester.pumpAndSettle();
    expect(find.text('1 item'), findsOneWidget);
    await tester.tap(find.text('Tickets'));
    await tester.pumpAndSettle();
    expect(find.text('Sala 05'), findsOneWidget);
    await tester.tap(find.text('Sell'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View cart'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Increase quantity'));
    await tester.pumpAndSettle();
    expect(find.text('90,000 LAK'), findsWidgets);
  });

  testWidgets('Desktop catalog sorts, selects and paginates', (tester) async {
    await showGallery(tester, const Size(1440, 900), backOffice: true);
    await chooseEnglish(tester);
    await tester.tap(find.text('Catalog'));
    await tester.pumpAndSettle();
    expect(find.byType(DataTable), findsOneWidget);
    await tester.tap(find.text('Price'));
    await tester.pumpAndSettle();
    expect(tester.widget<DataTable>(find.byType(DataTable)).sortColumnIndex, 2);
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    expect(find.text('Edit 1 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(find.text('9–12 / 12'), findsOneWidget);
  });

  testWidgets('Keyboard can focus gallery navigation and settings', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await showGallery(tester, const Size(390, 844));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      expect(find.byTooltip('ຕັ້ງຄ່າການສະແດງ'), findsOneWidget);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('Responsive phone and tablet tolerate enlarged text', (
    tester,
  ) async {
    await showGallery(tester, const Size(320, 740));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1024, 768);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Kitchen moves sample orders between stages without finance', (
    tester,
  ) async {
    await showGallery(tester, const Size(390, 844));
    await chooseEnglish(tester);
    await tester.tap(find.byTooltip('Gallery settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Kitchen'));
    await tester.tap(find.text('Kitchen'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start preparing'));
    await tester.pumpAndSettle();
    expect(find.text('No orders here'), findsOneWidget);
    await tester.tap(find.text('Preparing'));
    await tester.pumpAndSettle();
    expect(find.text('Mark ready'), findsOneWidget);
    expect(find.textContaining('LAK'), findsNothing);
  });

  testWidgets(
    'Payment preview guards insufficient cash and transfer confirmation',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: PosLocale.delegates,
          supportedLocales: PosLocale.supported,
          locale: const Locale('en'),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: PosPaymentSelector(total: 130000),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Insufficient funds'), findsOneWidget);
      final preview = find.widgetWithText(FilledButton, 'Preview payment');
      expect(tester.widget<FilledButton>(preview).onPressed, isNull);
      await tester.tap(find.text('Exact cash'));
      await tester.pumpAndSettle();
      expect(find.text('Change 0 LAK'), findsOneWidget);
      expect(tester.widget<FilledButton>(preview).onPressed, isNotNull);
      await tester.tap(find.text('Transfer'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(preview).onPressed, isNull);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(preview).onPressed, isNotNull);
    },
  );

  test('Every brand preserves AA text and status contrast in both themes', () {
    double contrast(Color first, Color second) {
      final a = first.computeLuminance();
      final b = second.computeLuminance();
      return a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
    }

    for (final accent in PosBrand.values) {
      for (final brightness in Brightness.values) {
        final colors = PosTheme.build(
          accent,
          brightness,
          const Locale('lo'),
        ).colorScheme;
        expect(
          contrast(colors.primary, colors.onPrimary),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrast(colors.surface, colors.onSurface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrast(colors.surface, colors.onSurfaceVariant),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrast(colors.primaryContainer, colors.onPrimaryContainer),
          greaterThanOrEqualTo(4.5),
        );
      }
    }
    for (final tone in PosTone.values) {
      expect(
        contrast(Color(tone.ink), Color(tone.fill)),
        greaterThanOrEqualTo(4.5),
      );
    }
  });
}
