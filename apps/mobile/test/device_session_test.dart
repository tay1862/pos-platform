import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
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
  Duration ttl = const Duration(minutes: 15),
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
  ttl: ttl,
);

class _Vault implements DeviceCredentialStore {
  DeviceCredential? saved;
  String? failedWrite;

  @override
  Future<DeviceCredential?> read() async => saved;

  @override
  Future<void> save(DeviceCredential credential) async {
    if (failedWrite != null && credential.refresh == failedWrite) {
      throw PlatformException(code: 'test_write_failed');
    }
    saved = credential;
  }

  @override
  Future<void> clear() async => saved = null;
}

class _DeviceApi implements DeviceApi {
  _DeviceApi(this.current);
  DeviceGrant current;
  Completer<DeviceGrant>? awaitingActivation;
  DeviceAuthIssue? failedRefresh;
  Duration? retryAfter;
  VoidCallback? onRefresh;
  VoidCallback? onIdentify;
  Future<void> Function()? onRevoke;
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
    onRefresh?.call();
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
    onIdentify?.call();
    return current.identity;
  }

  @override
  Future<void> revoke(String access) async {
    revocations.add(access);
    await onRevoke?.call();
  }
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
    final api = _DeviceApi(grant)
      ..failedRefresh = DeviceAuthIssue.connectionUnavailable;
    final session = DeviceSession(api, vault);
    addTearDown(session.dispose);
    await session.restore();

    await session.unlock('516209');
    expect(session.step, DeviceSessionStep.locked);
    expect(session.failure?.issue, DeviceAuthIssue.connectionUnavailable);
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

  for (final locked in [false, true]) {
    test(
      'logout from the ${locked ? 'PIN screen' : 'workspace'} survives a restart before revocation',
      () async {
        final grant = _grant(DeviceRole.staff, _firstRefresh);
        final vault = _Vault();
        final api = _DeviceApi(grant);
        final session = DeviceSession(api, vault);
        addTearDown(session.dispose);
        await session.restore();
        await _activate(session);
        if (locked) session.lock();

        final entered = Completer<void>();
        final release = Completer<void>();
        api.current = _grant(DeviceRole.staff, _secondRefresh);
        api.onRevoke = () {
          entered.complete();
          return release.future;
        };
        final signingOut = session.signOut();
        await entered.future;
        expect(session.step, DeviceSessionStep.activation);
        expect(session.identity, isNull);
        expect(vault.saved, isNull);
        expect(api.activeRefreshes, locked ? [_firstRefresh] : isEmpty);

        final restarted = DeviceSession(api, vault);
        addTearDown(restarted.dispose);
        await restarted.restore();
        expect(restarted.step, DeviceSessionStep.activation);
        expect(restarted.identity, isNull);
        release.completeError(
          const DeviceAuthFailure(DeviceAuthIssue.unavailable),
        );
        await signingOut;
        expect(session.failure?.issue, DeviceAuthIssue.signOutUnconfirmed);
        expect(vault.saved, isNull);
      },
    );
  }

  for (final issue in [
    DeviceAuthIssue.unavailable,
    DeviceAuthIssue.malformedResponse,
  ]) {
    test(
      '${issue.name} during refresh preserves recovery on restart',
      () async {
        final grant = _grant(DeviceRole.staff, _firstRefresh);
        final vault = _Vault()
          ..saved = DeviceCredential(grant.identity, grant.refresh);
        final api = _DeviceApi(grant)
          ..failedRefresh = issue
          ..onRefresh = () => expect(vault.saved?.refresh, isNull);
        final session = DeviceSession(api, vault);
        await session.restore();
        await session.unlock('516209');
        expect(session.step, DeviceSessionStep.activation);
        expect(session.failure?.issue, DeviceAuthIssue.activationRequired);
        session.dispose();

        final resumed = DeviceSession(api, vault);
        addTearDown(resumed.dispose);
        await resumed.restore();
        await resumed.unlock('516209');
        expect(resumed.step, DeviceSessionStep.activation);
        expect(resumed.failure?.issue, DeviceAuthIssue.activationRequired);
        expect(resumed.identity, isNull);
        expect(api.activeRefreshes, [_firstRefresh]);
      },
    );
  }

  test(
    'a failed secure write after rotation never retries the consumed refresh',
    () async {
      final first = _grant(DeviceRole.staff, _firstRefresh);
      final next = _grant(DeviceRole.staff, _secondRefresh);
      final vault = _Vault()
        ..saved = DeviceCredential(first.identity, first.refresh)
        ..failedWrite = next.refresh;
      final api = _DeviceApi(next);
      final session = DeviceSession(api, vault);
      await session.restore();
      await session.unlock('516209');
      expect(session.failure?.issue, DeviceAuthIssue.activationRequired);
      expect(vault.saved?.refresh, isNull);
      session.dispose();

      final resumed = DeviceSession(api, vault);
      addTearDown(resumed.dispose);
      await resumed.restore();
      await resumed.unlock('516209');
      expect(resumed.step, DeviceSessionStep.activation);
      expect(api.activeRefreshes, [first.refresh]);
    },
  );

  test('access expiry includes network and PIN verification time', () async {
    const ttl = Duration(seconds: 1);
    var now = Duration.zero;
    final grant = _grant(DeviceRole.staff, _firstRefresh, ttl: ttl);
    final pending = Completer<DeviceGrant>();
    final api = _DeviceApi(grant)..awaitingActivation = pending;
    final vault = _Vault();
    final session = DeviceSession(api, vault, monotonicNow: () => now);
    addTearDown(session.dispose);
    await session.restore();
    final activating = _activate(session);
    now += ttl;
    pending.complete(grant);
    await activating;
    expect(session.step, DeviceSessionStep.locked);
    expect(session.failure?.issue, DeviceAuthIssue.sessionExpired);
    expect(vault.saved?.refresh, _firstRefresh);

    api.current = _grant(DeviceRole.staff, _secondRefresh, ttl: ttl);
    api.onIdentify = () => now += ttl;
    await session.unlock('516209');
    expect(session.step, DeviceSessionStep.locked);
    expect(session.failure?.issue, DeviceAuthIssue.sessionExpired);
    expect(session.identity, isNull);
    expect(vault.saved?.refresh, _secondRefresh);
  });

  test(
    'secure record is device-oriented and isolated by HTTPS origin',
    () async {
      const storage = FlutterSecureStorage();
      FlutterSecureStorage.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp('pos-revision-');
      addTearDown(() => directory.delete(recursive: true));
      Future<File> revision() async => File('${directory.path}/revision');
      final first = SecureDeviceCredentials(
        Uri.parse('https://one.example.test'),
        storage: storage,
        revisionFile: revision,
      );
      final second = SecureDeviceCredentials(
        Uri.parse('https://two.example.test'),
        storage: storage,
        revisionFile: revision,
      );
      final grant = _grant(DeviceRole.kitchen, _firstRefresh);
      await first.save(DeviceCredential(grant.identity, grant.refresh));

      final persisted = (await storage.readAll()).entries.single;
      final record = jsonDecode(persisted.value) as Map<String, Object?>;
      expect(
        record.keys,
        unorderedEquals(['identity', 'refresh_token', 'revision']),
      );
      expect(persisted.value, isNot(contains(_memoryAccess)));
      expect((await first.read())?.identity.role, DeviceRole.kitchen);
      expect(await second.read(), isNull);
      expect((await first.read())?.refresh, _firstRefresh);
      await first.clear();
      expect(await first.read(), isNull);
      // The vault may restart with an older file after an asynchronous write.
      // Its revision must match the durable file before a token can be used.
      await storage.write(key: persisted.key, value: persisted.value);
      final loaded = await first.read();
      expect(loaded?.identity.role, DeviceRole.kitchen);
      expect(loaded?.refresh, isNull);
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
      expect(vault.saved?.refresh, _secondRefresh);
      await tester.pump(const Duration(seconds: 10));
      expect(tester.widget<FilledButton>(unlock).onPressed, isNotNull);
    },
  );

  testWidgets('workspace lock uses only the remaining access time', (
    tester,
  ) async {
    var now = Duration.zero;
    const ttl = Duration(seconds: 3);
    final grant = _grant(DeviceRole.kitchen, _firstRefresh);
    final vault = _Vault()
      ..saved = DeviceCredential(grant.identity, grant.refresh);
    final api = _DeviceApi(_grant(DeviceRole.kitchen, _secondRefresh, ttl: ttl))
      ..onIdentify = () => now += const Duration(seconds: 2);
    await tester.pumpWidget(
      NativeDeviceApp(
        session: DeviceSession(api, vault, monotonicNow: () => now),
        platform: 'android',
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '516209');
    await tester.tap(find.widgetWithText(FilledButton, 'ປົດລັອກ'));
    await tester.pumpAndSettle();
    expect(find.text('ຄົວ'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('ຄົວ'), findsNothing);
    expect(find.byType(TextFormField), findsOneWidget);
  });
}
