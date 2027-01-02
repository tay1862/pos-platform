import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/employees/owner_employee_roster.dart';
import 'package:pos_backoffice/employees/owner_employee_roster_panel.dart';
import 'package:pos_localization/pos_localization.dart';

const _branch = (tenantId: 'business', storeId: 'branch-a');
const _other = (tenantId: 'business', storeId: 'branch-b');
const _longLao = 'ພະນັກງານຕົວຢ່າງ ກຸ່ມທົດສອບ ຊື່ຍາວສຳລັບກວດໜ້າຈໍໂທລະສັບ';

String _id(int value) =>
    '00000000-0000-0000-0000-${value.toString().padLeft(12, '0')}';

Map<String, Object?> _row(int value) => {
  'id': _id(value),
  'display_name': 'Example employee $value',
  'role': value.isEven ? 'KITCHEN' : 'STAFF',
  'status': switch (value) {
    2 => 'INACTIVE',
    26 => 'REVOKED',
    _ => 'ACTIVE',
  },
  'version': value,
};

Map<String, Object?> _first() => {
  'items': [for (var i = 1; i <= OwnerEmployeeRoster.pageSize; i++) _row(i)],
  'next_after': _id(OwnerEmployeeRoster.pageSize),
};

Map<String, Object?> _second() => {
  'items': [_row(26)],
  'next_after': null,
};

Widget _app(
  OwnerEmployeeRosterReader reader, {
  StoreRef store = _branch,
  Locale locale = const Locale('en'),
}) => MaterialApp(
  locale: locale,
  supportedLocales: PosLocale.supported,
  localizationsDelegates: PosLocale.delegates,
  home: Scaffold(
    body: ListView(
      children: [OwnerEmployeeRosterPanel(scope: store, reader: reader)],
    ),
  ),
);

Future<void> _tap(WidgetTester tester, String text) async {
  final label = find.text(text);
  await tester.ensureVisible(label);
  await tester.pumpAndSettle();
  await tester.tap(label.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  test('uses bounded cursors and decodes all three statuses', () async {
    final requests = <String>[];
    final reader = OwnerEmployeeRoster((path) async {
      requests.add(path);
      return requests.length == 1 ? _first() : _second();
    });
    final first = await reader.readEmployees();
    expect(first.rows, hasLength(25));
    expect(first.rows[0].role, EmployeeRosterRole.staff);
    expect(first.rows[0].status, EmployeeRosterStatus.active);
    expect(first.rows[1].status, EmployeeRosterStatus.inactive);
    final next = await reader.readEmployees(after: first.next);
    expect(requests, [
      '/v1/employees?limit=25',
      '/v1/employees?limit=25&after=${_id(25)}',
    ]);
    expect(next.next, isNull);
    final row = next.rows.single;
    expect(row.displayName, 'Example employee 26');
    expect(row.role, EmployeeRosterRole.kitchen);
    expect(row.status, EmployeeRosterStatus.revoked);
    expect(row.version, 26);
  });

  test('rejects invalid roster values and non-advancing cursors', () async {
    final invalid = isA<OwnerAuthFailure>();
    for (final patch in <Map<String, Object?>>[
      {'role': 'OWNER'},
      {'status': 'UNKNOWN'},
      {'display_name': ' '},
      {'version': 0},
      {'version': 9007199254740992},
      {'id': _id(0)},
    ]) {
      final adapter = OwnerEmployeeRoster((_) async {
        return {
          'items': [
            {..._row(1), ...patch},
          ],
          'next_after': null,
        };
      });
      await expectLater(adapter.readEmployees(), throwsA(invalid));
    }
    final adapter = OwnerEmployeeRoster((_) async => _second());
    await expectLater(adapter.readEmployees(after: _id(26)), throwsA(invalid));
    final badCursor = OwnerEmployeeRoster((_) async {
      return {..._first(), 'next_after': _id(24)};
    });
    await expectLater(badCursor.readEmployees(), throwsA(invalid));
  });

  testWidgets('lazy roster retries failed next page with its exact cursor', (
    tester,
  ) async {
    final requests = <String>[];
    final reader = OwnerEmployeeRoster((path) {
      requests.add(path);
      if (requests.length == 2) throw StateError('synthetic failure');
      return Future.value(path.contains('after=') ? _second() : _first());
    });
    await tester.pumpWidget(_app(reader));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    await _tap(tester, 'Employees');
    expect(find.text('Page 1'), findsOneWidget);
    expect(
      find.text(
        'Confirm current branch assignment and work permissions separately.',
      ),
      findsOneWidget,
    );
    expect(find.text('Example employee 1'), findsOneWidget);
    expect(find.text('Membership status: Inactive'), findsOneWidget);
    await _tap(tester, 'Next');
    expect(find.text('Could not load'), findsOneWidget);
    expect(find.text('Example employee 1'), findsNothing);
    await _tap(tester, 'Retry');
    expect(find.text('Page 2'), findsOneWidget);
    expect(find.text('Role: Kitchen'), findsOneWidget);
    expect(find.text('Membership status: Revoked'), findsOneWidget);
    expect(find.text('Version: 26'), findsOneWidget);
    expect(find.text(_id(26)), findsNothing);
    expect(requests[1], requests[2]);
    await _tap(tester, 'Previous');
    expect(requests.last, '/v1/employees?limit=25');
    expect(find.text('Page 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch replacement discards an unresolved old roster read', (
    tester,
  ) async {
    final pending = Completer<Map<String, Object?>>();
    final reader = OwnerEmployeeRoster((_) => pending.future);
    await tester.pumpWidget(_app(reader));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employees'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    final empty = OwnerEmployeeRoster((_) async {
      return {'items': [], 'next_after': null};
    });
    await tester.pumpWidget(_app(empty, store: _other));
    await tester.pumpAndSettle();
    expect(find.text('Employees'), findsOneWidget);
    pending.complete(_first());
    await _tap(tester, 'Employees');
    expect(find.text('No employees on this page'), findsOneWidget);
    expect(find.text('Example employee 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Lao and Thai roster stay usable at 320 dp and 200% text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 844);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final reader = OwnerEmployeeRoster((_) async {
      return {
        'items': [
          {..._row(26), 'display_name': _longLao},
        ],
        'next_after': null,
      };
    });
    await tester.pumpWidget(_app(reader, locale: const Locale('lo')));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(OutlinedButton, 'ພະນັກງານ');
    expect(tester.getSize(toggle).height, greaterThanOrEqualTo(48));
    await _tap(tester, 'ພະນັກງານ');
    expect(find.text(_longLao), findsOneWidget);
    expect(find.text('ສະຖານະສະມາຊິກ: ຖືກຖອນສິດ'), findsOneWidget);
    await tester.pumpWidget(_app(reader, locale: const Locale('th')));
    await tester.pumpAndSettle();
    expect(find.text('สถานะสมาชิก: ถูกเพิกถอน'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
