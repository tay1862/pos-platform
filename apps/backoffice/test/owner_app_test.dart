import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_app.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';

const _branch = OwnerStore(
  (tenantId: 'tenant-a', storeId: 'branch-a'),
  'Synthetic business',
  'Synthetic branch',
);

class _OwnerGateway implements OwnerGateway {
  bool needsSetup = false;
  bool signedIn = false;
  bool unexpectedStore = false;
  StoreRef? selected;

  @override
  Future<OwnerIdentity> identity() async {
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
    signedIn = true;
  }

  @override
  Future<OwnerStorePage> stores({StoreRef? after}) async {
    expect(signedIn, isTrue);
    return const OwnerStorePage([_branch], null);
  }

  @override
  Future<OwnerIdentity> selectStore(StoreRef store) async {
    selected = unexpectedStore
        ? (tenantId: 'tenant-a', storeId: 'unexpected')
        : store;
    return identity();
  }

  @override
  Future<void> signOut() async {
    signedIn = false;
    selected = null;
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
}
