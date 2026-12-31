import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_app.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';

const _business = OwnerBusiness('tenant-a', 'Synthetic business');
const _otherBusiness = OwnerBusiness('tenant-b', 'Other business');
const _otherBranch = OwnerStore(
  (tenantId: 'tenant-b', storeId: 'branch-b'),
  'Other business',
  'Other branch',
);
const _branch2 = OwnerStore(
  (tenantId: 'tenant-a', storeId: 'branch-a2'),
  'Synthetic business',
  'Second branch',
);
const _branch = OwnerStore(
  (tenantId: 'tenant-a', storeId: 'branch-a'),
  'Synthetic business',
  'Synthetic branch',
);

class _OwnerGateway implements OwnerGateway {
  bool needsSetup = false;
  bool signedIn = false;
  bool unexpectedStore = false;
  bool changedScope = false;
  @override
  bool signOutPending = false;
  OwnerAuthIssue? passkeyFailure;
  Future<void> Function()? pendingIdentity;
  Future<void> Function()? pendingSignOut;
  int identityChecks = 0;
  bool multipleBusinesses = false;
  bool multipleBranches = false;
  final businessRequests = <String?>[];
  final storeRequests = <(String, String?)>[];
  StoreRef? selected;

  @override
  Future<OwnerIdentity> identity() async {
    identityChecks++;
    await pendingIdentity?.call();
    if (!signedIn) throw const OwnerAuthFailure(OwnerAuthIssue.unauthorized);
    return OwnerIdentity('owner', selected);
  }

  @override
  Future<OwnerLoginStep> signIn(String email, String password) async {
    expect((email, password), ('owner@example.test', 'Synthetic password'));
    return needsSetup
        ? const OwnerSetup('fixture')
        : const OwnerAssertion('fixture', {});
  }

  @override
  Future<OwnerEnrollment> startEnrollment(OwnerSetup setup, String code) async {
    expect(code, 'test-mail-code');
    return const OwnerEnrollment('fixture', {});
  }

  @override
  Future<void> enrollPasskey(OwnerEnrollment enrollment) async {
    needsSetup = false;
  }

  @override
  Future<void> verifyPasskey(OwnerAssertion assertion) async {
    if (passkeyFailure case final issue?) throw OwnerAuthFailure(issue);
    signedIn = true;
  }

  @override
  Future<OwnerBusinessPage> businesses({String? after}) async {
    expect(signedIn, isTrue);
    businessRequests.add(after);
    if (!multipleBusinesses) return const OwnerBusinessPage([_business], null);
    if (after == null) return const OwnerBusinessPage([_business], 'tenant-a');
    return const OwnerBusinessPage([_otherBusiness], null);
  }

  @override
  Future<OwnerStorePage> stores(OwnerBusiness business, {String? after}) async {
    expect(signedIn, isTrue);
    storeRequests.add((business.id, after));
    if (business.id == _otherBusiness.id) {
      return const OwnerStorePage([_otherBranch], null);
    }
    if (multipleBranches) {
      if (after == null) return const OwnerStorePage([_branch], 'branch-a');
      return const OwnerStorePage([_branch2], null);
    }
    return const OwnerStorePage([_branch], null);
  }

  @override
  Future<OwnerIdentity> selectStore(StoreRef store) async {
    selected = unexpectedStore
        ? (tenantId: 'tenant-a', storeId: 'unexpected')
        : store;
    if (changedScope) {
      selected = null;
      return OwnerIdentity('owner', store);
    }
    return identity();
  }

  @override
  Future<void> signOut() async {
    signOutPending = true;
    await pendingSignOut?.call();
    signedIn = false;
    selected = null;
    signOutPending = false;
  }
}

Future<void> _password(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).at(0), 'owner@example.test');
  await tester.enterText(find.byType(TextField).at(1), 'Synthetic password');
  await tester.tap(find.widgetWithText(FilledButton, 'ເຂົ້າລະບົບ'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Owner passkey and verified branch are required to enter Back Office',
    (tester) async {
      final gateway = _OwnerGateway();
      await tester.pumpWidget(OwnerApp(gateway: gateway));
      await tester.pumpAndSettle();
      expect(find.text('Back Office'), findsNothing);

      await _password(tester);
      expect(gateway.signedIn, isFalse);
      expect(find.text(_branch.storeName), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'ໃຊ້ passkey'));
      await tester.pumpAndSettle();
      expect(gateway.signedIn, isTrue);
      expect(find.text('Back Office'), findsNothing);
      await tester.tap(find.text(_business.name));
      await tester.pumpAndSettle();

      gateway.unexpectedStore = true;
      await tester.tap(find.text(_branch.storeName));
      await tester.pumpAndSettle();
      expect(find.text('Back Office'), findsNothing);
      gateway.unexpectedStore = false;
      await tester.tap(find.text(_branch.storeName));
      await tester.pumpAndSettle();
      expect(gateway.selected, _branch.id);
      expect(find.text('Back Office'), findsOneWidget);
      expect(
        find.text('${_branch.storeName} · ${_branch.tenantName}'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'ອອກຈາກລະບົບ'));
      await tester.pumpAndSettle();
      expect(gateway.signedIn, isFalse);
      expect(find.text('Back Office'), findsNothing);
    },
  );

  testWidgets(
    'first passkey setup restarts password sign-in before scope selection',
    (tester) async {
      final gateway = _OwnerGateway()..needsSetup = true;
      await tester.pumpWidget(OwnerApp(gateway: gateway));
      await tester.pumpAndSettle();
      await _password(tester);
      await tester.enterText(find.byType(TextField), 'test-mail-code');
      await tester.tap(find.widgetWithText(FilledButton, 'ຢືນຢັນ'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'ສ້າງ passkey'));
      await tester.pumpAndSettle();
      expect(gateway.needsSetup, isFalse);
      expect(gateway.signedIn, isFalse);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.text(_branch.storeName), findsNothing);
    },
  );

  testWidgets(
    'logout keeps the workspace locked across reload until confirmed',
    (tester) async {
      final response = Completer<void>();
      final gateway = _OwnerGateway()
        ..signedIn = true
        ..selected = _branch.id
        ..pendingSignOut = () => response.future;
      await tester.pumpWidget(OwnerApp(gateway: gateway));
      await tester.pumpAndSettle();
      expect(find.text('Back Office'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'ອອກຈາກລະບົບ'));
      await tester.pump();
      expect(find.text('Back Office'), findsNothing);
      expect(gateway.signOutPending, isTrue);
      final before = gateway.identityChecks;

      await tester.pumpWidget(
        OwnerApp(key: const ValueKey('reloaded'), gateway: gateway),
      );
      await tester.pumpAndSettle();
      expect(find.text('Back Office'), findsNothing);
      expect(gateway.identityChecks, before);
      response.completeError(
        const OwnerAuthFailure(OwnerAuthIssue.unavailable),
      );
      await tester.pumpAndSettle();
      expect(gateway.signedIn, isTrue);

      gateway.pendingSignOut = null;
      await tester.tap(
        find.widgetWithText(FilledButton, 'ລອງອອກຈາກລະບົບອີກຄັ້ງ'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(2));
      expect(gateway.signOutPending, isFalse);
      expect(gateway.signedIn, isFalse);
    },
  );

  testWidgets(
    'a local passkey cancellation can retry and a lost submission resets sign-in',
    (tester) async {
      final gateway = _OwnerGateway()..passkeyFailure = OwnerAuthIssue.passkey;
      await tester.pumpWidget(OwnerApp(gateway: gateway));
      await tester.pumpAndSettle();
      await _password(tester);
      final usePasskey = find.widgetWithText(FilledButton, 'ໃຊ້ passkey');
      await tester.tap(usePasskey);
      await tester.pumpAndSettle();
      expect(usePasskey, findsOneWidget);

      gateway.passkeyFailure = OwnerAuthIssue.unavailable;
      await tester.tap(usePasskey);
      await tester.pumpAndSettle();
      expect(usePasskey, findsNothing);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(gateway.signedIn, isFalse);
    },
  );

  testWidgets('the branch is checked again before workspace entry', (
    tester,
  ) async {
    final gateway = _OwnerGateway()
      ..signedIn = true
      ..changedScope = true;
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    expect(find.text(_business.name), findsOneWidget);
    await tester.tap(find.text(_business.name));
    await tester.pumpAndSettle();
    expect(find.text(_branch.storeName), findsOneWidget);
    await tester.tap(find.text(_branch.storeName));
    await tester.pumpAndSettle();
    expect(find.text('Back Office'), findsNothing);
    expect(find.byType(TextField), findsNWidgets(2));
  });

  testWidgets(
    'business pagination and switching clear the previous branch list',
    (tester) async {
      final gateway = _OwnerGateway()
        ..signedIn = true
        ..multipleBusinesses = true
        ..multipleBranches = true;
      await tester.pumpWidget(OwnerApp(gateway: gateway));
      await tester.pumpAndSettle();
      expect(gateway.storeRequests, isEmpty);
      await tester.tap(find.text('ເບິ່ງທຸລະກິດເພີ່ມ'));
      await tester.pumpAndSettle();
      expect(gateway.businessRequests, [null, 'tenant-a']);
      await tester.tap(find.text(_otherBusiness.name));
      await tester.pumpAndSettle();
      expect(find.text(_otherBranch.storeName), findsOneWidget);
      expect(find.text(_branch.storeName), findsNothing);
      await tester.tap(find.text('ປ່ຽນທຸລະກິດ'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_business.name));
      await tester.pumpAndSettle();
      expect(find.text(_otherBranch.storeName), findsNothing);
      expect(find.text(_branch.storeName), findsOneWidget);
      await tester.tap(find.text('ເບິ່ງສາຂາເພີ່ມ'));
      await tester.pumpAndSettle();
      expect(find.text(_branch2.storeName), findsOneWidget);
      expect(find.text(_branch.storeName), findsOneWidget);
      expect(gateway.storeRequests, [
        ('tenant-b', null),
        ('tenant-a', null),
        ('tenant-a', 'branch-a'),
      ]);
    },
  );

  testWidgets('returning to the tab requires current session scope', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final gateway = _OwnerGateway()
      ..signedIn = true
      ..selected = _branch.id;
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    expect(find.text('Back Office'), findsOneWidget);
    final before = gateway.identityChecks;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(gateway.identityChecks, before);

    final response = Completer<void>();
    gateway
      ..signedIn = false
      ..pendingIdentity = () => response.future;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(gateway.identityChecks, before + 1);
    expect(find.text('Back Office'), findsNothing);

    response.complete();
    await tester.pumpAndSettle();
    expect(gateway.identityChecks, before + 1);
    expect(find.text('Back Office'), findsNothing);
    expect(find.byType(TextField), findsNWidgets(2));
  });
}
