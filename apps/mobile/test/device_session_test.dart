import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_mobile/auth/device_api.dart';
import 'package:pos_mobile/auth/device_app.dart';
import 'package:pos_mobile/auth/device_credentials.dart';
import 'package:pos_mobile/auth/device_session.dart';

const _syntheticId = '00000000-0000-4000-8000-000000000123';
const _firstRefresh = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
const _secondRefresh = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
const _memoryAccess = 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC';

DeviceGrant _grant(
  DeviceRole role,
  String refresh, {
  int epoch = 1,
  String deviceId = _syntheticId,
}) => DeviceGrant(
  identity: DeviceIdentity(
    tenantId: _syntheticId,
    storeId: _syntheticId,
    userId: _syntheticId,
    membershipId: _syntheticId,
    deviceId: deviceId,
    role: role,
    permissionEpoch: epoch,
  ),
  access: _memoryAccess,
  refresh: refresh,
  ttl: const Duration(minutes: 15),
);

class _Vault implements DeviceCredentialStore {
  DeviceCredential? saved;

  @override
  Future<DeviceCredential?> read() async => saved;

  @override
  Future<void> save(DeviceCredential credential) async => saved = credential;

  @override
  Future<void> clear() async => saved = null;
}

class _DeviceApi implements DeviceApi {
  _DeviceApi(this.current);
  DeviceGrant current;
  Completer<DeviceGrant>? awaitingActivation;
  DeviceAuthIssue? failedRefresh;
  Duration? retryAfter;
  final activeRefreshes = <String>[];
  final revocations = <String>[];

  @override
  Future<DeviceGrant> activate({
    required String code,
    required String pin,
    required String name,
    required String platform,
  }) async {
    expect(
      (code, pin, name, platform),
      ('synthetic', '516209', 'Local test', 'android'),
    );
    return awaitingActivation?.future ?? current;
  }

  @override
  Future<DeviceGrant> refresh(String refresh) async {
    activeRefreshes.add(refresh);
    if (failedRefresh case final issue?) {
      throw DeviceAuthFailure(issue, retryAfter: retryAfter);
    }
    return current;
  }

  @override
  Future<void> verifyPin(String access, String pin) async {
    expect(access, _memoryAccess);
    if (pin != '516209') {
      throw const DeviceAuthFailure(DeviceAuthIssue.rejected);
    }
  }

  @override
  Future<DeviceIdentity> identify(String access) async {
    expect(access, _memoryAccess);
    return current.identity;
  }

  @override
  Future<void> revoke(String access) async => revocations.add(access);
}

Future<void> _activate(DeviceSession session) => session.activate(
  code: 'synthetic',
  pin: '516209',
  name: 'Local test',
  platform: 'android',
);

void main() {
  test('activation stores refresh, restart locks, and unlock uses the current role', () async {
    final vault = _Vault();
    final api = _DeviceApi(_grant(DeviceRole.staff, _firstRefresh));
    final first = DeviceSession(api, vault);
    await first.restore();
    expect(first.step, DeviceSessionStep.activation);
    await _activate(first);
    expect(first.identity?.role, DeviceRole.staff);
    expect(vault.saved?.refresh, _firstRefresh);
    first.dispose();

    final resumed = DeviceSession(api, vault);
    addTearDown(resumed.dispose);
    await resumed.restore();
    expect(resumed.step, DeviceSessionStep.locked);
    expect(resumed.identity, isNull);
    expect(api.activeRefreshes, isEmpty);

    api.current = _grant(DeviceRole.kitchen, _secondRefresh, epoch: 2);
    await resumed.unlock('516208');
    expect(resumed.step, DeviceSessionStep.locked);
    expect(resumed.failure?.issue, DeviceAuthIssue.rejected);
    expect(vault.saved?.refresh, _secondRefresh);
    expect(resumed.identity, isNull);

    api.current = _grant(DeviceRole.kitchen, _firstRefresh, epoch: 2);
    await resumed.unlock('516209');
    expect(api.activeRefreshes, [_firstRefresh, _secondRefresh]);
    expect(resumed.step, DeviceSessionStep.workspace);
    expect(resumed.identity?.role, DeviceRole.kitchen);
    expect(resumed.identity?.permissionEpoch, 2);
    await resumed.signOut();
    expect(api.revocations, [_memoryAccess]);
    expect(vault.saved, isNull);
    expect(resumed.step, DeviceSessionStep.activation);
  });

  test('unreachable server keeps it locked and an explicit revocation clears login', () async {
    final grant = _grant(DeviceRole.staff, _firstRefresh);
    final vault = _Vault()
      ..saved = DeviceCredential(grant.identity, grant.refresh);
    final api = _DeviceApi(grant)..failedRefresh = DeviceAuthIssue.unavailable;
    final session = DeviceSession(api, vault);
    addTearDown(session.dispose);
    await session.restore();

    await session.unlock('516209');
    expect(session.step, DeviceSessionStep.locked);
    expect(session.failure?.issue, DeviceAuthIssue.unavailable);
    expect(session.identity, isNull);
    expect(vault.saved?.refresh, _firstRefresh);

    api.failedRefresh = DeviceAuthIssue.rejected;
    await session.unlock('516209');
    expect(session.step, DeviceSessionStep.activation);
    expect(vault.saved, isNull);
    expect(session.identity, isNull);
  });

  test(
    'locking during activation keeps the completed session behind the lock',
    () async {
      final grant = _grant(DeviceRole.staff, _firstRefresh);
      final vault = _Vault();
      final pending = Completer<DeviceGrant>();
      final api = _DeviceApi(grant)..awaitingActivation = pending;
      final session = DeviceSession(api, vault);
      addTearDown(session.dispose);
      await session.restore();

      final request = _activate(session);
      session.lock();
      pending.complete(grant);
      await request;
      expect(vault.saved?.refresh, _firstRefresh);
      expect(session.step, DeviceSessionStep.locked);
      expect(session.identity, isNull);
    },
  );

  test('a refresh for a different device cannot open the workspace', () async {
    final original = _grant(DeviceRole.staff, _firstRefresh);
    final vault = _Vault()
      ..saved = DeviceCredential(original.identity, original.refresh);
    final api = _DeviceApi(
      _grant(
        DeviceRole.staff,
        _secondRefresh,
        deviceId: '00000000-0000-4000-8000-000000000999',
      ),
    );
    final session = DeviceSession(api, vault);
    addTearDown(session.dispose);
    await session.restore();
    await session.unlock('516209');
    expect(session.identity, isNull);
    expect(session.step, DeviceSessionStep.activation);
    expect(session.failure?.issue, DeviceAuthIssue.rejected);
    expect(vault.saved, isNull);
  });

  test(
    'secure record is device-oriented and isolated by HTTPS origin',
    () async {
      const storage = FlutterSecureStorage();
      FlutterSecureStorage.setMockInitialValues({});
      final first = SecureDeviceCredentials(
        Uri.parse('https://one.example.test'),
        storage: storage,
      );
      final second = SecureDeviceCredentials(
        Uri.parse('https://two.example.test'),
        storage: storage,
      );
      final grant = _grant(DeviceRole.kitchen, _firstRefresh);
      await first.save(DeviceCredential(grant.identity, grant.refresh));

      final records = await storage.readAll();
      final record = jsonDecode(records.values.single) as Map<String, Object?>;
      expect(record.keys, unorderedEquals(['identity', 'refresh_token']));
      expect(records.values.single, isNot(contains(_memoryAccess)));
      expect((await first.read())?.identity.role, DeviceRole.kitchen);
      expect(await second.read(), isNull);
      await first.clear();
      expect(await first.read(), isNull);
    },
  );

  testWidgets(
    'Kitchen opens from its own device identity and locks after idle',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final grant = _grant(DeviceRole.kitchen, _firstRefresh);
      final vault = _Vault()
        ..saved = DeviceCredential(grant.identity, grant.refresh);
      final api = _DeviceApi(_grant(DeviceRole.kitchen, _secondRefresh));
      await tester.pumpWidget(
        NativeDeviceApp(
          session: DeviceSession(api, vault),
          platform: 'android',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ຄົວ'), findsNothing);
      await tester.enterText(find.byType(TextFormField), '516209');
      await tester.tap(find.widgetWithText(FilledButton, 'ປົດລັອກ'));
      await tester.pumpAndSettle();
      expect(find.text('ຄົວ'), findsOneWidget);
      expect(find.text('ຂາຍ'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(find.text('ຄົວ'), findsNothing);
      expect(find.byType(TextFormField), findsOneWidget);
      api.failedRefresh = DeviceAuthIssue.rateLimited;
      api.retryAfter = const Duration(seconds: 10);
      await tester.enterText(find.byType(TextFormField), '516209');
      final unlock = find.widgetWithText(FilledButton, 'ປົດລັອກ');
      await tester.tap(unlock);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(unlock).onPressed, isNull);
      await tester.pump(const Duration(seconds: 10));
      expect(tester.widget<FilledButton>(unlock).onPressed, isNotNull);
    },
  );
}
