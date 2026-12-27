import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_design_system/src/admin_preview.dart';
import 'package:pos_design_system/src/auth_preview.dart';
import 'package:pos_design_system/src/examples.dart';
import 'package:pos_design_system/src/finance_preview.dart';
import 'package:pos_design_system/src/operations_preview.dart';
import 'package:pos_design_system/src/preview_widgets.dart';

import 'gallery_test.dart' show chooseEnglish, showGallery;

Future<void> tapLabel(WidgetTester tester, String text) async {
  await tester.pumpAndSettle();
  final target = find.text(text).first;
  await Scrollable.ensureVisible(tester.element(target), alignment: .32);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> showSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Gallery settings'));
  await tester.pumpAndSettle();
}

Future<void> closeSheet(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await tester.pumpAndSettle();
}

Future<void> selectRole(WidgetTester tester, String role) async {
  await showSettings(tester);
  await tapLabel(tester, role);
  await closeSheet(tester);
}

Future<void> fixture(
  WidgetTester tester,
  Widget child, {
  bool offline = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: PosLocale.delegates,
      supportedLocales: PosLocale.supported,
      locale: const Locale('en'),
      theme: PosTheme.build(
        PosBrand.forest,
        Brightness.light,
        const Locale('en'),
      ),
      home: Scaffold(
        body: GalleryConnection(
          offline: offline,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: child,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('All twelve compact items use equal, fully visible 3 × 4 cards', (
    tester,
  ) async {
    await showGallery(tester, const Size(390, 844));
    final cards = find.byType(PosProductCard);
    expect(cards, findsNWidgets(12));
    final bounds = [for (var i = 0; i < 12; i++) tester.getRect(cards.at(i))];
    expect(bounds.map((r) => r.size).toSet(), hasLength(1));
    expect(bounds.map((r) => r.left).toSet(), hasLength(3));
    expect(bounds.map((r) => r.top).toSet(), hasLength(4));
    expect(bounds.every((r) => r.width >= 48 && r.height >= 48), isTrue);
    expect(
      bounds.last.bottom,
      lessThan(tester.getTopLeft(find.byType(PosCartBar)).dy),
    );
    expect(
      tester.widgetList<PosProductCard>(cards).map((w) => w.item.id).toSet(),
      hasLength(12),
    );
    expect(find.byTooltip('ທີ່ມາຂອງຮູບ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Staff receipts are denied, granted, then revoked', (
    tester,
  ) async {
    await showGallery(tester, const Size(390, 844));
    await chooseEnglish(tester);
    expect(find.text('Receipts'), findsNothing);
    await tapLabel(tester, 'More');
    await tapLabel(tester, 'Preview denied receipt access');
    expect(find.text('Receipt access denied'), findsOneWidget);
    expect(find.textContaining('#R-0042'), findsNothing);
    await closeSheet(tester);
    await showSettings(tester);
    await tapLabel(tester, 'Grant sample receipt access');
    await closeSheet(tester);
    await tapLabel(tester, 'Receipts');
    expect(find.textContaining('#R-0042'), findsOneWidget);
    await tapLabel(tester, '#R-0042 · Sala 05');
    await tapLabel(tester, 'Preview COPY reprint');
    expect(find.text('Receipt copy'), findsOneWidget);
    await closeSheet(tester);
    await showSettings(tester);
    await tapLabel(tester, 'Grant sample receipt access');
    await closeSheet(tester);
    expect(find.text('Receipts'), findsNothing);
    expect(find.textContaining('#R-0042'), findsNothing);
  });

  testWidgets(
    'Staff and Owner Sales retain separate drafts after switching identity',
    (tester) async {
      await showGallery(tester, const Size(390, 844));
      await chooseEnglish(tester);
      await tapLabel(tester, 'Grilled wings');
      await tapLabel(tester, 'Tickets');
      await tapLabel(tester, 'Sell');
      expect(find.text('1 item'), findsOneWidget);
      await selectRole(tester, 'Owner');
      await tapLabel(tester, 'More');
      await tapLabel(tester, 'Sales workspace');
      expect(find.text('0 items'), findsOneWidget);
      await tapLabel(tester, 'Grilled wings');
      await tapLabel(tester, 'Grilled wings');
      expect(find.text('2 items'), findsOneWidget);
      await selectRole(tester, 'Staff');
      expect(find.text('1 item'), findsOneWidget);
      await selectRole(tester, 'Owner');
      await tapLabel(tester, 'Sales workspace');
      expect(find.text('2 items'), findsOneWidget);
    },
  );

  testWidgets(
    'Offline blocks tender and privileged confirmation, while receipts and cart draft stay visible',
    (tester) async {
      await showGallery(tester, const Size(390, 844));
      await chooseEnglish(tester);
      await tapLabel(tester, 'Grilled wings');
      await showSettings(tester);
      await tapLabel(tester, 'Offline');
      expect(find.text('1 item'), findsOneWidget);
      await tapLabel(tester, 'View cart');
      expect(find.text('Grilled wings'), findsWidgets);
      await closeSheet(tester);
      await selectRole(tester, 'Owner');
      await tapLabel(tester, 'More');
      expect(find.text('Offline'), findsWidgets);
      await tapLabel(tester, 'Checkout and tenders');
      await tapLabel(tester, 'Exact cash');
      expect(find.text('Offline · Read only'), findsOneWidget);
      final payment = find.widgetWithText(FilledButton, 'Preview payment');
      expect(tester.widget<FilledButton>(payment).onPressed, isNull);
      await closeSheet(tester);
      await tapLabel(tester, 'Full refund');
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Review refund'),
            )
            .onPressed,
        isNull,
      );
      await closeSheet(tester);
      await tapLabel(tester, 'Receipt history');
      expect(find.textContaining('#R-0042'), findsOneWidget);
    },
  );

  testWidgets(
    'Auth and PIN have semantic controls and work at 200% on a 320dp phone',
    (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      try {
        await fixture(tester, const OwnerAuthPreview());
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        expect(FocusManager.instance.primaryFocus?.context, isNotNull);
        await tapLabel(tester, 'Fill sample password');
        await tapLabel(tester, 'Continue sample');
        expect(find.text('Sample email / MFA code: 246810'), findsOneWidget);
        await tester.enterText(find.byType(TextFormField).last, '246810');
        await tapLabel(tester, 'Check code');
        expect(find.text('Sample verification complete'), findsOneWidget);
        await tapLabel(tester, 'Recover account');
        await tapLabel(tester, 'Preview recovery email');
        await tapLabel(tester, 'Open sample reset step');
        expect(find.text('Verification code'), findsOneWidget);
        await fixture(tester, const PinPreview());
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        for (final key in ['2', '4', '6', '8', '1', '0']) {
          await tapLabel(tester, key);
        }
        expect(find.text('Sample PIN unlocked'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'Activation distinguishes expiry, incorrect code and sample QR use',
    (tester) async {
      await fixture(tester, const ActivationPreview());
      await tester.enterText(find.byType(TextFormField), '000000');
      await tapLabel(tester, 'Check invite code');
      expect(find.text('Incorrect invitation code'), findsOneWidget);
      await tapLabel(tester, 'QR');
      await tapLabel(tester, 'Simulate expired invitation');
      expect(find.text('Invitation expired'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Simulate QR scan'),
            )
            .onPressed,
        isNull,
      );
      await tapLabel(tester, 'Simulate expired invitation');
      await tapLabel(tester, 'Simulate QR scan');
      expect(find.text('Sample invitation used'), findsOneWidget);
    },
  );

  testWidgets(
    'Split preserves one source unit; merge chooses different source and target',
    (tester) async {
      await fixture(tester, const TicketWorkflowPreview('S09'));
      await tapLabel(tester, 'Grilled wings · #1');
      await tapLabel(tester, 'Grilled wings · #2');
      await tapLabel(tester, 'Orange juice · #3');
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .last
            .onChanged,
        isNull,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is PreviewValue &&
              widget.label == 'Remaining on source' &&
              widget.value == '20,000 LAK',
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextFormField), 'Sample deck');
      await tapLabel(tester, 'Confirm split preview');
      expect(find.text('Split preview reviewed'), findsOneWidget);
      await fixture(
        tester,
        const TicketWorkflowPreview('S08', key: ValueKey('merge')),
      );
      await tapLabel(tester, 'Takeaway · #0127');
      expect(find.text('130,000 LAK'), findsOneWidget);
    },
  );

  testWidgets(
    'Reports, catalogue, and permission states stay reachable at 200%',
    (tester) async {
      await showGallery(tester, const Size(390, 844));
      await chooseEnglish(tester);
      await selectRole(tester, 'Owner');
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tapLabel(tester, 'Reports');
      await tapLabel(tester, 'Tenders');
      expect(find.text('Cash'), findsOneWidget);
      for (final (state, expected) in [
        ('Empty', 'Nothing here yet'),
        ('Error', 'Could not load'),
        ('Permission denied', 'Permission denied'),
      ]) {
        await showSettings(tester);
        await tapLabel(tester, state);
        expect(find.text(expected), findsWidgets);
      }
      await tester.pumpWidget(
        const PosGallery(key: ValueKey('back-office'), backOffice: true),
      );
      await tester.pumpAndSettle();
      await tapLabel(tester, 'ເມນູ');
      expect(find.byType(DataTable), findsNothing);
      await tapLabel(tester, 'ຄາເຟ່');
      expect(find.textContaining('CF01'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Import mapping, print queue and shift close are distinct guarded previews',
    (tester) async {
      await fixture(tester, const ImportPreview());
      await tapLabel(tester, 'Load sample CSV');
      await tester.ensureVisible(find.text('item_name').at(1));
      await tester.tap(find.text('item_name').at(1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('retail_price').at(2));
      await tester.tap(find.text('retail_price').at(2));
      await tester.pumpAndSettle();
      await tapLabel(tester, 'Validate sample rows');
      expect(find.text('Row 3 · invalid price'), findsOneWidget);
      await tapLabel(tester, 'Skip the invalid row');
      await tapLabel(tester, 'Confirm 2 sample rows');
      expect(find.text('Sample import reviewed'), findsOneWidget);
      await fixture(tester, const PrinterWorkflowPreview('P04'));
      await tapLabel(tester, 'Unknown');
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Preview COPY job'),
            )
            .onPressed,
        isNull,
      );
      await tapLabel(tester, 'Manually reviewed in preview');
      await tapLabel(tester, 'Preview COPY job');
      expect(find.text('COPY · simulated queue'), findsOneWidget);
      await fixture(tester, const FinancePreview('F09'));
      await tester.enterText(find.byType(TextFormField), '490000');
      await tapLabel(tester, 'Review closing variance');
      expect(find.text('-10,000 LAK'), findsOneWidget);
    },
  );

  testWidgets('Desktop station filter and archived product preview', (
    tester,
  ) async {
    await showGallery(tester, const Size(1440, 900), backOffice: true);
    await chooseEnglish(tester);
    await tapLabel(tester, 'Catalog');
    await tapLabel(tester, 'Cafe');
    expect(tester.widget<DataTable>(find.byType(DataTable)).rows, hasLength(2));
    await tapLabel(tester, 'Iced Lao coffee');
    expect(find.text('Route to station'), findsOneWidget);
    expect(find.text('Attach a modifier group'), findsOneWidget);
    expect(
      tester.widget<Image>(find.byType(Image).last).semanticLabel,
      'Sample product image',
    );
    await tapLabel(tester, 'Archive product');
    await tester.enterText(
      find.byType(TextFormField).last,
      'Sample seasonal item',
    );
    await tapLabel(tester, 'Confirm');
    expect(find.text('Archived in preview'), findsOneWidget);
  });

  testWidgets(
    'Ticket grid, age sort, round status and add-order draft target',
    (tester) async {
      await showGallery(tester, const Size(390, 844));
      await chooseEnglish(tester);
      await tapLabel(tester, 'Tickets');
      await tester.tap(find.byTooltip('Grid view'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(PosTicketCard).at(0)).top,
        tester.getRect(find.byType(PosTicketCard).at(1)).top,
      );
      await tapLabel(tester, 'Oldest first');
      expect(
        tester.widget<PosTicketCard>(find.byType(PosTicketCard).first).id,
        '0127',
      );
      await tapLabel(tester, 'Ready to serve');
      expect(find.byType(PosTicketCard), findsOneWidget);
      await tapLabel(tester, 'All');
      await tapLabel(tester, 'Sala 05');
      expect(find.text('Order round 1'), findsOneWidget);
      expect(find.text('Order round 2'), findsOneWidget);
      expect(find.text('2 × Orange juice'), findsOneWidget);
      await tapLabel(tester, 'Add order to this ticket');
      expect(find.text('Draft for #0125'), findsOneWidget);
    },
  );

  testWidgets('Repeated ticket selection retargets the same retained draft', (
    tester,
  ) async {
    await showGallery(tester, const Size(390, 844));
    await chooseEnglish(tester);
    await tapLabel(tester, 'Tickets');
    await tapLabel(tester, 'Sala 05');
    await tapLabel(tester, 'Add order to this ticket');
    expect(find.text('Draft for #0125'), findsOneWidget);
    await tapLabel(tester, 'Grilled wings');
    await tapLabel(tester, 'View cart');
    await tapLabel(tester, 'Choose ticket for draft');
    expect(find.text('Takeaway · #0127'), findsOneWidget);
    await tapLabel(tester, 'VIP · #0126');
    expect(find.text('Draft for #0126'), findsOneWidget);
    await tapLabel(tester, 'Tickets');
    await tapLabel(tester, 'Sala 05');
    await tapLabel(tester, 'Add order to this ticket');
    expect(find.text('Draft for #0125'), findsOneWidget);
    expect(find.text('1 item'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tablet selects the ticket directly from its inline cart', (
    tester,
  ) async {
    await showGallery(tester, const Size(1024, 768));
    await chooseEnglish(tester);
    await tapLabel(tester, 'Grilled wings');
    await tapLabel(tester, 'Choose ticket for draft');
    expect(find.text('Choose a ticket'), findsOneWidget);
    await tapLabel(tester, 'Takeaway · #0127');
    expect(find.text('Draft for #0127'), findsOneWidget);
    expect(find.text('Choose a ticket'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Kitchen station details expose selected and cancelled units', (
    tester,
  ) async {
    await showGallery(tester, const Size(390, 844));
    await chooseEnglish(tester);
    await selectRole(tester, 'Kitchen');
    await tapLabel(tester, 'View job units');
    expect(find.textContaining('Cancelled'), findsOneWidget);
    await tapLabel(tester, 'Grilled wings · #1');
    await tapLabel(tester, 'Review selected units');
    expect(find.text('Reviewed'), findsOneWidget);
    await closeSheet(tester);
    await tapLabel(tester, 'Bar');
    await tapLabel(tester, 'Preparing');
    await tapLabel(tester, 'Mark ready');
    await tapLabel(tester, 'Ready');
    expect(find.textContaining('Lime mint soda'), findsOneWidget);
    expect(find.textContaining('LAK'), findsNothing);
  });

  testWidgets('Every registered detail opens a real gallery body', (
    tester,
  ) async {
    final scenarios = [
      ...ticketExamples,
      ...kitchenExamples,
      ...staffExamples,
      ...ownerExamples,
      ...managementExamples,
      ...backOfficeExamples,
    ];
    await fixture(
      tester,
      Builder(
        builder: (context) => PosButton(
          'Open scenario',
          key: const ValueKey('open'),
          onPressed: () {},
        ),
      ),
    );
    final root = tester.element(find.byKey(const ValueKey('open')));
    for (final scenario in scenarios) {
      showScenario(root, scenario);
      await tester.pumpAndSettle();
      expect(find.text(scenario.en), findsWidgets, reason: scenario.id);
      expect(tester.takeException(), isNull, reason: scenario.id);
      await closeSheet(tester);
    }
  });
}
