import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/settings/owner_branch_settings.dart';
import 'package:pos_backoffice/settings/owner_branch_settings_panel.dart';
import 'package:pos_localization/pos_localization.dart';

const _store = (tenantId: 'fixture-tenant', storeId: 'fixture-store');
const _other = (tenantId: 'fixture-tenant', storeId: 'other-store');

Map<String, Object?> _profile() => {
  'id': _store.storeId,
  'name': 'Fixture branch',
  'currency': 'LAK',
  'timezone': 'Asia/Vientiane',
  'day_cutoff': '04:30:00',
  'version': 3,
  'business_time_version': 2,
};

Map<String, Object?> _settings() => {
  'store_id': _store.storeId,
  'version': 1,
  'theme': 'SYSTEM',
  'operating_days': [7, 5, 6],
};

class _Reader implements OwnerBranchSettingsReader {
  final profileReads = <StoreRef>[];
  final settingsReads = <StoreRef>[];
  Future<BranchProfile> Function()? profile;
  Future<BranchSettings> Function()? settings;

  @override
  Future<BranchProfile> readBranchProfile(StoreRef store) async {
    profileReads.add(store);
    return profile?.call() ??
        OwnerBranchSettings((_) async => _profile()).readBranchProfile(store);
  }

  @override
  Future<BranchSettings> readBranchSettings(StoreRef store) async {
    settingsReads.add(store);
    return settings?.call() ??
        OwnerBranchSettings((_) async => _settings()).readBranchSettings(store);
  }
}

Widget _app(
  _Reader reader, {
  StoreRef store = _store,
  Locale locale = const Locale('lo'),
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
          children: [OwnerBranchSettingsPanel(reader: reader, store: store)],
        ),
      ),
    ),
  ),
);

void main() {
  test(
    'selected branch profile and typed legacy defaults decode independently',
    () async {
      final requests = <String>[];
      final adapter = OwnerBranchSettings((path) async {
        requests.add(path);
        return path == '/v1/settings' ? _settings() : _profile();
      });
      final profile = await adapter.readBranchProfile(_store);
      final settings = await adapter.readBranchSettings(_store);
      expect(requests, ['/v1/stores/fixture-store', '/v1/settings']);
      expect(
        (
          profile.name,
          profile.currency,
          profile.timezone,
          profile.dayCutoff,
          profile.version,
          profile.businessTimeVersion,
        ),
        ('Fixture branch', 'LAK', 'Asia/Vientiane', '04:30:00', 3, 2),
      );
      expect((settings.version, settings.theme), (1, StoreTheme.system));
      expect(settings.operatingDays, [5, 6, 7]);
      expect(() => settings.operatingDays.add(4), throwsUnsupportedError);
      final legacy = await OwnerBranchSettings(
        (_) async => {
          ..._settings(),
          'version': 0,
          'operating_days': [1, 2, 3, 4, 5, 6, 7],
        },
      ).readBranchSettings(_store);
      expect((legacy.version, legacy.theme), (0, StoreTheme.system));
      expect(legacy.operatingDays, [1, 2, 3, 4, 5, 6, 7]);
    },
  );

  test(
    'malformed versions, mismatched branch and invalid data fail explicitly',
    () async {
      final invalid = isA<OwnerAuthFailure>().having(
        (e) => e.issue,
        'issue',
        OwnerAuthIssue.unavailable,
      );
      for (final patch in <Map<String, Object?>>[
        {'id': 'other-store'},
        {'currency': 'USD'},
        {'name': ' '},
        {'timezone': null},
        {'day_cutoff': '25:00'},
        {'day_cutoff': '04:00:99'},
        {'version': 0},
        {'business_time_version': 0},
        {'version': 9007199254740992},
      ]) {
        final adapter = OwnerBranchSettings(
          (_) async => {..._profile(), ...patch},
        );
        await expectLater(adapter.readBranchProfile(_store), throwsA(invalid));
      }
      for (final patch in <Map<String, Object?>>[
        {'store_id': 'other-store'},
        {'theme': 'UNKNOWN'},
        {'version': -1},
        {'version': 0},
        {
          'version': 0,
          'theme': 'DARK',
          'operating_days': [1, 2, 3, 4, 5, 6, 7],
        },
        {'operating_days': []},
        {
          'operating_days': [0],
        },
        {
          'operating_days': [8],
        },
        {
          'operating_days': [5, 5],
        },
        {
          'operating_days': ['5'],
        },
      ]) {
        final adapter = OwnerBranchSettings(
          (_) async => {..._settings(), ...patch},
        );
        await expectLater(adapter.readBranchSettings(_store), throwsA(invalid));
      }
      final adapter = OwnerBranchSettings(
        (_) async => {..._settings()}..remove('theme'),
      );
      await expectLater(adapter.readBranchSettings(_store), throwsA(invalid));
    },
  );

  testWidgets(
    'branch settings load on demand and independently retry without hiding profile',
    (tester) async {
      final reader = _Reader()
        ..settings = () async => throw StateError('fixture failure');
      await tester.pumpWidget(_app(reader));
      await tester.pumpAndSettle();
      expect(reader.profileReads, isEmpty);
      expect(reader.settingsReads, isEmpty);
      await tester.tap(find.text('ການຕັ້ງຄ່າສາຂາ'));
      await tester.pumpAndSettle();
      expect(reader.profileReads, [_store]);
      expect(reader.settingsReads, [_store]);
      expect(find.text('ເຂດເວລາ: Asia/Vientiane'), findsOneWidget);
      expect(find.text('ລອງໃໝ່'), findsOneWidget);
      reader.settings = null;
      await tester.ensureVisible(find.text('ລອງໃໝ່'));
      await tester.tap(find.text('ລອງໃໝ່'));
      await tester.pumpAndSettle();
      expect(reader.profileReads, [_store]);
      expect(reader.settingsReads, [_store, _store]);
      expect(find.text('ວັນເປີດຮ້ານ: ສຸກ, ເສົາ, ອາທິດ'), findsOneWidget);
      expect(find.text('ເວີຊັນການຕັ້ງຄ່າ: 1'), findsOneWidget);
      expect(find.text('ລອງໃໝ່'), findsNothing);
      final refreshed = Completer<BranchSettings>();
      reader.settings = () => refreshed.future;
      final refreshButton = find.text('ໂຫຼດຄືນ: ຄ່າເລີ່ມຕົ້ນຂອງຮ້ານ');
      await tester.ensureVisible(refreshButton);
      await tester.tap(refreshButton);
      await tester.pump();
      expect(reader.settingsReads, [_store, _store, _store]);
      expect(reader.profileReads, [_store]);
      expect(find.text('ເຂດເວລາ: Asia/Vientiane'), findsOneWidget);
      expect(find.text('ໂທນເລີ່ມຕົ້ນຮ້ານ: ຕາມລະບົບ'), findsNothing);
      expect(refreshButton, findsNothing);
      refreshed.complete(
        BranchSettings(
          version: 2,
          theme: StoreTheme.dark,
          operatingDays: [5, 6, 7],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ໂທນເລີ່ມຕົ້ນຮ້ານ: ມືດ'), findsOneWidget);
      expect(find.text('ເວີຊັນການຕັ້ງຄ່າ: 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('ປິດການຕັ້ງຄ່າສາຂາ'));
      await tester.tap(find.text('ປິດການຕັ້ງຄ່າສາຂາ'));
      await tester.pumpAndSettle();
      expect(find.text('ເຂດເວລາ: Asia/Vientiane'), findsNothing);
    },
  );

  testWidgets(
    'closing or changing workspace suppresses late profile and settings',
    (tester) async {
      final profile = Completer<BranchProfile>();
      final settings = Completer<BranchSettings>();
      final reader = _Reader();
      reader.profile = () => profile.future;
      reader.settings = () => settings.future;
      await tester.pumpWidget(_app(reader, locale: const Locale('en')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Branch settings'));
      await tester.pump();
      expect(reader.profileReads, [_store]);
      expect(reader.settingsReads, [_store]);
      await tester.pumpWidget(
        _app(reader, store: _other, locale: const Locale('en')),
      );
      await tester.pump();
      profile.complete(
        const BranchProfile(
          name: 'Late old branch',
          currency: 'LAK',
          timezone: 'Asia/Vientiane',
          dayCutoff: '04:30',
          version: 1,
          businessTimeVersion: 1,
        ),
      );
      settings.complete(
        BranchSettings(version: 1, theme: StoreTheme.dark, operatingDays: [1]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Branch settings'), findsOneWidget);
      expect(find.textContaining('Late old branch'), findsNothing);
      expect(find.text('Store default theme: Dark'), findsNothing);
    },
  );

  testWidgets('narrow Lao high text scale remains scrollable', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final reader = _Reader();
    await tester.pumpWidget(_app(reader, scale: 2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ການຕັ້ງຄ່າສາຂາ'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final days = find.text('ວັນເປີດຮ້ານ: ສຸກ, ເສົາ, ອາທິດ');
    await tester.ensureVisible(days);
    expect(days, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
