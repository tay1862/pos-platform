import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/stations/owner_station_inventory.dart';
import 'package:pos_backoffice/stations/owner_station_inventory_panel.dart';
import 'package:pos_localization/pos_localization.dart';

const _scope = (tenantId: 'fixture-business', storeId: 'branch-a');
const _other = (tenantId: 'fixture-business', storeId: 'branch-b');
const _member = '00000000-0000-4000-8000-000000000009';
const _station = '00000000-0000-4000-8000-000000000001';
const _second = '00000000-0000-4000-8000-000000000002';

Map<String, Object?> _kitchen() => {
  'id': _station,
  'name': 'Synthetic kitchen',
  'icon_key': 'kitchen',
  'target_seconds': 420,
  'kds_enabled': true,
  'active': true,
  'version': 5,
  'membership_ids': [_member],
};

Map<String, Object?> _bar() => {
  'id': _second,
  'name': 'Synthetic bar',
  'icon_key': 'local-custom',
  'target_seconds': 90,
  'kds_enabled': false,
  'active': false,
  'version': 1,
};

Widget _app(
  OwnerStationInventoryReader reader, {
  StoreRef scope = _scope,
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
          children: [OwnerStationInventoryPanel(scope: scope, reader: reader)],
        ),
      ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.pumpAndSettle();
  final target = find.text(text);
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'reads the exact unpaginated station response and projects configuration',
    () async {
      final reader = OwnerStationInventory((path) async {
        expect(path, '/v1/stations');
        return [_bar(), _kitchen()];
      });
      final rows = await reader.readStations();
      expect(rows.map((row) => row.name), [
        'Synthetic bar',
        'Synthetic kitchen',
      ]);
      expect(
        (
          rows.last.id,
          rows.last.iconKey,
          rows.last.targetSeconds,
          rows.last.kdsEnabled,
          rows.last.active,
          rows.last.version,
        ),
        (_station, 'kitchen', 420, true, true, 5),
      );
      expect(rows.first.kdsEnabled, isFalse);
      expect(rows.first.active, isFalse);
      expect(() => rows.clear(), throwsUnsupportedError);
      expect(
        await OwnerStationInventory((_) async => []).readStations(),
        isEmpty,
      );
    },
  );

  test(
    'malformed station rows and an invented page fail the whole read',
    () async {
      for (final value in [
        {
          'items': [_kitchen()],
        },
        [_kitchen(), _kitchen()],
        [
          {..._kitchen(), 'target_seconds': 0},
        ],
        [
          {..._kitchen(), 'target_seconds': 1.5},
        ],
        [
          {..._kitchen(), 'active': 'false'},
        ],
        [
          {..._kitchen(), 'kds_enabled': null},
        ],
        [
          {..._kitchen(), 'version': 9007199254740992},
        ],
        [
          {..._kitchen(), 'icon_key': 'invalid/key'},
        ],
      ]) {
        await expectLater(
          OwnerStationInventory((_) async => value).readStations(),
          throwsA(isA<OwnerAuthFailure>()),
        );
      }
    },
  );

  test('nil station ID is not a valid inventory record', () async {
    final adapter = OwnerStationInventory(
      (_) async => [
        {..._kitchen(), 'id': '00000000-0000-0000-0000-000000000000'},
      ],
    );
    await expectLater(adapter.readStations(), throwsA(isA<OwnerAuthFailure>()));
  });

  testWidgets('immediate refresh and retry failures are shown, then recover', (
    tester,
  ) async {
    var calls = 0;
    final reader = OwnerStationInventory(
      (_) => switch (++calls) {
        1 => Future<Object?>.value([_kitchen()]),
        2 || 3 => Future<Object?>.error(
          const OwnerAuthFailure(OwnerAuthIssue.unavailable),
        ),
        _ => Future<Object?>.value([_bar()]),
      },
    );
    await tester.pumpWidget(_app(reader));
    await _tap(tester, 'Production stations');
    expect(find.text('Synthetic kitchen'), findsOneWidget);

    // Flush the rejected Future before the rebuilt FutureBuilder subscribes.
    await tester.tap(find.text('Refresh stations'));
    await tester.idle();
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('Could not load'), findsOneWidget);
    expect(find.text('Synthetic kitchen'), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.idle();
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('Could not load'), findsOneWidget);

    await _tap(tester, 'Retry');
    expect(calls, 4);
    expect(find.text('Could not load'), findsNothing);
    expect(find.text('Synthetic bar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lazy open displays independent configuration and refreshes', (
    tester,
  ) async {
    var calls = 0;
    final reader = OwnerStationInventory((path) async {
      expect(path, '/v1/stations');
      calls++;
      return [_kitchen(), _bar()];
    });
    await tester.pumpWidget(_app(reader));
    expect(calls, 0);
    await _tap(tester, 'Production stations');
    expect(calls, 1);
    for (final label in [
      'Synthetic kitchen',
      'Synthetic bar',
      'Icon · kitchen',
      'Icon · local-custom',
      'Configured status · Active',
      'Configured status · Inactive',
      'KDS enabled',
      'KDS disabled',
      'Target time · 420 s',
      'Target time · 90 s',
      'Version · 5',
      'Version · 1',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining(_member), findsNothing);
    expect(find.textContaining(_station), findsNothing);
    await _tap(tester, 'Refresh stations');
    expect(calls, 2);
    await _tap(tester, 'Close stations');
    expect(find.text('Synthetic kitchen'), findsNothing);
  });

  testWidgets('a failed read retries to an empty branch in Thai', (
    tester,
  ) async {
    var calls = 0;
    final reader = OwnerStationInventory((_) async {
      if (++calls == 1) {
        throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
      }
      return [];
    });
    await tester.pumpWidget(_app(reader, locale: const Locale('th')));
    await _tap(tester, 'รายการสถานีผลิต');
    expect(find.text('โหลดไม่สำเร็จ'), findsOneWidget);
    await _tap(tester, 'ลองใหม่');
    expect(calls, 2);
    expect(find.text('สาขานี้ยังไม่มีสถานีที่ตั้งค่าไว้'), findsOneWidget);
  });

  testWidgets('changing branch closes a pending panel and drops its result', (
    tester,
  ) async {
    final old = Completer<Object?>();
    var calls = 0;
    final reader = OwnerStationInventory((_) async {
      calls++;
      return calls == 1 ? old.future : [_bar()];
    });
    await tester.pumpWidget(_app(reader, locale: const Locale('lo')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ລາຍການສະຖານີ'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.pumpWidget(
      _app(reader, scope: _other, locale: const Locale('lo')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(calls, 1);
    await _tap(tester, 'ລາຍການສະຖານີ');
    old.complete([_kitchen()]);
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Synthetic bar'), findsOneWidget);
    expect(find.text('Synthetic kitchen'), findsNothing);
  });

  testWidgets('long configuration values wrap at 320 dp and 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final reader = OwnerStationInventory(
      (_) async => [
        {
          ..._kitchen(),
          'name': 'A longer synthetic station name for a narrow viewport',
          'icon_key': List.filled(64, 'x').join(),
        },
      ],
    );
    await tester.pumpWidget(_app(reader, scale: 2));
    await _tap(tester, 'Production stations');
    expect(
      find.text('A longer synthetic station name for a narrow viewport'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
