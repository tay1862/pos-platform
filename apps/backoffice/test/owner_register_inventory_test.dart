import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/registers/owner_register_inventory.dart';
import 'package:pos_backoffice/registers/owner_register_inventory_panel.dart';
import 'package:pos_localization/pos_localization.dart';

const _store = (tenantId: 'business', storeId: 'store-a');
const _other = (tenantId: 'business', storeId: 'store-b');

String _id(int value) =>
    '00000000-0000-0000-0000-${value.toString().padLeft(12, '0')}';
Map<String, Object?> _row(int value, {bool active = true}) => {
  'id': _id(value),
  'name': 'Fixture register $value',
  'receipt_series_id': _id(value + 1000),
  'active': active,
  'version': value,
};

Map<String, Object?> _first() => {
  'items': [for (var i = 1; i <= 25; i++) _row(i, active: i != 2)],
  'next_after': _id(25),
};

Map<String, Object?> _second() => {
  'items': [_row(26, active: false)],
  'next_after': null,
};

class _Reader implements OwnerRegisterInventoryReader {
  final requests = <String?>[];
  bool failNext = false;
  Future<RegisterInventoryPage> Function()? response;
  @override
  Future<RegisterInventoryPage> readRegisters({String? after}) async {
    requests.add(after);
    if (response case final callback?) return callback();
    if (after != null && failNext) throw StateError('fixture failure');
    return OwnerRegisterInventory(
      (_) async => after == null ? _first() : _second(),
    ).readRegisters(after: after);
  }
}

Widget _app(
  _Reader reader, {
  StoreRef store = _store,
  Locale locale = const Locale('en'),
  double scale = 1,
}) => MaterialApp(
  locale: locale,
  supportedLocales: PosLocale.supported,
  localizationsDelegates: PosLocale.delegates,
  home: Scaffold(
    body: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: ListView(
          children: [OwnerRegisterInventoryPanel(reader: reader, scope: store)],
        ),
      ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  final viewport =
      Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  expect(
    viewport.contains(tester.getCenter(target)),
    isTrue,
    reason: '$label must be onscreen before tapping',
  );
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test('register inventory uses real 25-row UUID cursor contract', () async {
    final requests = <String>[];
    final adapter = OwnerRegisterInventory((path) async {
      requests.add(path);
      return Uri.parse(path).queryParameters['after'] == null
          ? _first()
          : _second();
    });
    final first = await adapter.readRegisters();
    expect(first.items.length, 25);
    expect(
      (first.items[1].name, first.items[1].active, first.items[1].version),
      ('Fixture register 2', false, 2),
    );
    final second = await adapter.readRegisters(after: first.next);
    expect(second.items.single.name, 'Fixture register 26');
    expect(second.next, isNull);
    expect(requests, [
      '/v1/registers?limit=25',
      '/v1/registers?limit=25&after=${_id(25)}',
    ]);
    expect(() => first.items.clear(), throwsUnsupportedError);
    final empty = await OwnerRegisterInventory(
      (_) async => {'items': [], 'next_after': null},
    ).readRegisters();
    expect(empty.items, isEmpty);
  });

  test(
    'malformed records, ordering and cursor cannot manufacture pages',
    () async {
      final invalid = isA<OwnerAuthFailure>().having(
        (error) => error.issue,
        'issue',
        OwnerAuthIssue.unavailable,
      );
      for (final patch in <Map<String, Object?>>[
        {'id': 'bad-id'},
        {'name': ''},
        {'receipt_series_id': 'bad'},
        {'active': 'true'},
        {'version': 0},
        {'version': 9007199254740992},
      ]) {
        final adapter = OwnerRegisterInventory(
          (_) async => {
            'items': [
              {..._row(1), ...patch},
            ],
            'next_after': null,
          },
        );
        await expectLater(adapter.readRegisters(), throwsA(invalid));
      }
      for (final payload in <Map<String, Object?>>[
        {
          'items': [_row(1)],
        },
        {
          'items': [_row(2), _row(1)],
          'next_after': null,
        },
        {
          'items': [_row(1), _row(1)],
          'next_after': null,
        },
        {
          'items': [_row(1)],
          'next_after': _id(1),
        },
        {'items': [], 'next_after': _id(1)},
        {..._first(), 'next_after': _id(24)},
        {
          'items': [for (var i = 1; i <= 26; i++) _row(i)],
          'next_after': null,
        },
      ]) {
        final adapter = OwnerRegisterInventory((_) async => payload);
        await expectLater(adapter.readRegisters(), throwsA(invalid));
      }
      final adapter = OwnerRegisterInventory(
        (_) async => {
          'items': [_row(1)],
          'next_after': null,
        },
      );
      await expectLater(adapter.readRegisters(after: _id(1)), throwsA(invalid));
    },
  );

  testWidgets(
    'lazy inventory page failure retries exact cursor and previous refresh use current page',
    (tester) async {
      final reader = _Reader()..failNext = true;
      await tester.pumpWidget(_app(reader));
      await tester.pumpAndSettle();
      expect(reader.requests, isEmpty);
      await _tap(tester, 'Registers');
      expect(reader.requests, [null]);
      expect(find.text('Fixture register 1'), findsOneWidget);
      expect(find.text('Status: Inactive'), findsOneWidget);
      // The 25-row page is taller than the viewport, but navigation is top.
      final viewport =
          Offset.zero &
          (tester.view.physicalSize / tester.view.devicePixelRatio);
      expect(viewport.contains(tester.getCenter(find.text('Next'))), isTrue);
      await _tap(tester, 'Next');
      expect(reader.requests, [null, _id(25)]);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Fixture register 1'), findsNothing);
      reader.failNext = false;
      await _tap(tester, 'Retry');
      expect(reader.requests, [null, _id(25), _id(25)]);
      expect(find.text('Fixture register 26'), findsOneWidget);
      expect(find.text('Version: 26'), findsOneWidget);
      await _tap(tester, 'Refresh registers');
      expect(reader.requests.last, _id(25));
      await _tap(tester, 'Previous');
      expect(reader.requests.last, isNull);
      expect(find.text('Fixture register 1'), findsOneWidget);
      await _tap(tester, 'Close registers');
      expect(find.text('Fixture register 1'), findsNothing);
    },
  );

  testWidgets(
    'failed additional page can restore last page without a new read',
    (tester) async {
      final reader = _Reader()..failNext = true;
      await tester.pumpWidget(_app(reader));
      await tester.pumpAndSettle();
      await _tap(tester, 'Registers');
      await _tap(tester, 'Next');
      await _tap(tester, 'Back to last loaded page');
      expect(reader.requests, [null, _id(25)]);
      expect(find.text('Fixture register 1'), findsOneWidget);
      expect(find.text('Page 1 · 25 registers'), findsOneWidget);
    },
  );

  testWidgets(
    'scope replacement ignores late read and does not load next scope while closed',
    (tester) async {
      final pending = Completer<RegisterInventoryPage>();
      final reader = _Reader();
      reader.response = () => pending.future;
      await tester.pumpWidget(_app(reader));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Registers'));
      await tester.pump();
      expect(reader.requests, [null]);
      await tester.pumpWidget(_app(reader, store: _other));
      pending.complete(
        RegisterInventoryPage([
          RegisterInventoryRow(_id(1), 'Old branch register', true, 1),
        ], null),
      );
      await tester.pumpAndSettle();
      expect(find.text('Old branch register'), findsNothing);
      expect(reader.requests, [null]);
      expect(find.text('Registers'), findsOneWidget);
    },
  );

  testWidgets('empty Lao inventory remains usable at narrow large-text size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final reader = _Reader();
    reader.response = () async => RegisterInventoryPage([], null);
    await tester.pumpWidget(_app(reader, locale: const Locale('lo'), scale: 2));
    await tester.pumpAndSettle();
    await _tap(tester, 'ລາຍການຈຸດຂາຍ');
    final empty = find.text('ບໍ່ມີຈຸດຂາຍໃນໜ້ານີ້');
    await tester.ensureVisible(empty);
    expect(empty, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
