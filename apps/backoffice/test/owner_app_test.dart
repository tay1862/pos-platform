import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_app.dart';
import 'package:pos_backoffice/auth/owner_business_catalog.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/employees/owner_employee_roster.dart';
import 'package:pos_backoffice/products/owner_product_catalog.dart';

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

class _ProductGateway extends _OwnerGateway
    implements OwnerProductReader, OwnerStoreProfileReader {
  final queries = <ProductQuery>[];
  List<ProductCategory> categories = const [
    ProductCategory('food', 'Fixture category'),
  ];
  Future<ProductPage> Function(ProductQuery)? response;
  final profileReads = <StoreRef>[];
  Future<String> Function(StoreRef)? profileResponse;

  @override
  Future<String> readSelectedStoreName(StoreRef store) async {
    profileReads.add(store);
    if (profileResponse case final load?) return load(store);
    return 'Restored fixture branch';
  }

  @override
  Future<ProductPage> readProducts(ProductQuery query) async {
    queries.add(query);
    if (response case final load?) return load(query);
    if (query.after != null) {
      return ProductPage([_product('Second product')], null);
    }
    return ProductPage([_product('First product')], 'first-cursor');
  }

  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) async =>
      ProductCategoryPage(categories, null);
}

class _EmployeeGateway extends _ProductGateway
    implements OwnerEmployeeRosterReader {
  final rosterReads = <StoreRef>[];

  @override
  Future<EmployeeRosterPage> readEmployees({String? after}) async {
    rosterReads.add(selected!);
    return EmployeeRosterPage(const [], null);
  }
}

ProductRow _product(String name) => ProductRow(
  id: name,
  name: name,
  sku: 'SKU-FIXTURE',
  category: 'food',
  effectivePrice: 27000,
  branchVersion: 0,
  archived: false,
  available: false,
);

void _desktop(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 950);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pick(WidgetTester tester, String label, String option) async {
  final field = find.byWidgetPredicate(
    (widget) =>
        widget is InputDecorator && widget.decoration.labelText == label,
  );
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Future<void> _password(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).at(0), 'owner@example.test');
  await tester.enterText(find.byType(TextField).at(1), 'Synthetic password');
  await tester.tap(find.widgetWithText(FilledButton, 'ເຂົ້າລະບົບ'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('selected Owner sees Employees only inside Branch management', (
    tester,
  ) async {
    _desktop(tester);
    final gateway = _EmployeeGateway()
      ..signedIn = true
      ..selected = _branch.id;
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    expect(find.text('ພະນັກງານ'), findsNothing);
    expect(gateway.rosterReads, isEmpty);

    await tester.tap(find.text('ຈັດການສາຂາ'));
    await tester.pumpAndSettle();
    expect(gateway.rosterReads, isEmpty);
    await tester.tap(find.text('ພະນັກງານ'));
    await tester.pumpAndSettle();
    expect(find.text('ບໍ່ມີພະນັກງານໃນໜ້ານີ້'), findsOneWidget);
    expect(gateway.rosterReads, [_branch.id]);

    await tester.tap(find.text('ເມນູສິນຄ້າ'));
    await tester.pumpAndSettle();
    expect(find.text('ບໍ່ມີພະນັກງານໃນໜ້ານີ້'), findsNothing);
    expect(gateway.rosterReads, [_branch.id]);
  });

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

  testWidgets('selected Owner catalog pages and resets on order and filters', (
    tester,
  ) async {
    _desktop(tester);
    final gateway = _ProductGateway()
      ..signedIn = true
      ..selected = _branch.id;
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('First product'), findsOneWidget);
    expect(find.text('27.000 ₭'), findsOneWidget);
    expect(gateway.queries.single.after, isNull);

    await tester.tap(find.text('ໜ້າຕໍ່ໄປ'));
    await tester.pumpAndSettle();
    expect(gateway.queries.last.after, 'first-cursor');
    expect(find.text('Second product'), findsOneWidget);

    await tester.tap(find.text('ໜ້າກ່ອນ'));
    await tester.pumpAndSettle();
    expect(gateway.queries.last.after, isNull);
    expect(find.text('First product'), findsOneWidget);

    await tester.tap(find.text('ໜ້າຕໍ່ໄປ'));
    await tester.pumpAndSettle();
    await _pick(tester, 'ຈັດລຽງ', 'ລາຄາສາຂາ');
    expect(gateway.queries.last.sort, ProductSort.price);
    expect(gateway.queries.last.after, isNull);
    await _pick(tester, 'ລຳດັບ', 'ລົງ');
    await _pick(tester, 'ໝວດໝູ່', 'Fixture category');
    await _pick(tester, 'ສະຖານະລາຍການ', 'ເກັບໄວ້');
    await _pick(tester, 'ສະຖານະສາຂາ', 'ໝົດ');
    final query = gateway.queries.last;
    expect(query.ascending, isFalse);
    expect(query.category, 'food');
    expect(query.archived, isTrue);
    expect(query.available, isFalse);
    expect(query.after, isNull);
  });

  testWidgets('a superseded catalog read cannot replace the current search', (
    tester,
  ) async {
    _desktop(tester);
    final late = Completer<ProductPage>();
    final gateway = _ProductGateway()
      ..signedIn = true
      ..selected = _branch.id
      ..response = (query) async {
        if (query.search == 'old') return late.future;
        return const ProductPage([], null);
      };
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    final submit = find.text('ຄົ້ນຫາ');
    await tester.enterText(field, 'old');
    await tester.tap(submit);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.enterText(field, '  ອາຫານ  ');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(gateway.queries.last.search, 'ອາຫານ');
    expect(find.text('ບໍ່ພົບສິນຄ້າ'), findsOneWidget);

    late.complete(ProductPage([_product('Stale product')], null));
    await tester.pumpAndSettle();
    expect(find.text('Stale product'), findsNothing);
    expect(find.text('ບໍ່ພົບສິນຄ້າ'), findsOneWidget);
  });

  testWidgets('compact catalog falls back to readable cards at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final gateway = _ProductGateway()
      ..signedIn = true
      ..selected = _branch.id;
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('First product'),
      250,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.byType(DataTable), findsNothing);
    expect(find.text('First product'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('restored Owner branch shows the profile name after loading', (
    tester,
  ) async {
    _desktop(tester);
    final profile = Completer<String>();
    final gateway = _ProductGateway()
      ..signedIn = true
      ..selected = _branch.id
      ..profileResponse = (_) => profile.future;
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    expect(gateway.profileReads, [_branch.id]);
    expect(find.text('ກຳລັງໂຫຼດຊື່ສາຂາ'), findsOneWidget);
    expect(find.text('First product'), findsOneWidget);
    profile.complete('Restored fixture branch');
    await tester.pumpAndSettle();
    expect(find.text('ສາຂາທີ່ເລືອກ · Restored fixture branch'), findsOneWidget);
    expect(find.text('ກຳລັງໂຫຼດຊື່ສາຂາ'), findsNothing);
    expect(gateway.profileReads, [_branch.id]);
  });

  testWidgets('profile failure shows only the confirmed branch ID', (
    tester,
  ) async {
    _desktop(tester);
    final gateway = _ProductGateway()
      ..signedIn = true
      ..selected = _branch.id
      ..profileResponse = (_) async =>
          throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    expect(find.text('ລະຫັດສາຂາທີ່ເລືອກ · branch-a'), findsOneWidget);
    expect(find.text('ສາຂາທີ່ເລືອກ · Restored fixture branch'), findsNothing);
    expect(find.text('First product'), findsOneWidget);
    expect(gateway.selected, _branch.id);
  });

  testWidgets('sign-out discards a pending branch label', (tester) async {
    _desktop(tester);
    final profile = Completer<String>();
    final gateway = _ProductGateway()
      ..signedIn = true
      ..selected = _branch.id
      ..profileResponse = (_) => profile.future;
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    expect(find.text('ກຳລັງໂຫຼດຊື່ສາຂາ'), findsOneWidget);

    await tester.tap(find.text('ອອກຈາກລະບົບ'));
    await tester.pumpAndSettle();
    profile.complete('Discarded fixture branch');
    await tester.pumpAndSettle();
    expect(find.textContaining('Discarded fixture branch'), findsNothing);
    expect(find.text('First product'), findsNothing);
    expect(gateway.signedIn, isFalse);
  });

  testWidgets('changing branch clears the old Products viewport and cursor', (
    tester,
  ) async {
    _desktop(tester);
    final gateway = _ProductGateway()
      ..signedIn = true
      ..multipleBranches = true
      ..selected = _branch.id;
    final oldRead = Completer<ProductPage>();
    final oldProfile = Completer<String>();
    gateway.profileResponse = (_) => oldProfile.future;
    gateway.response = (query) async {
      if (gateway.selected == _branch2.id) {
        return ProductPage([_product('New branch product')], null);
      }
      if (query.after != null) return oldRead.future;
      return ProductPage([_product('Old branch product')], 'old-cursor');
    };
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ໜ້າຕໍ່ໄປ'));
    await tester.pump();
    expect(gateway.queries.last.after, 'old-cursor');

    await tester.tap(find.text('ປ່ຽນສາຂາ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_business.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ເບິ່ງສາຂາເພີ່ມ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_branch2.storeName));
    await tester.pumpAndSettle();
    expect(gateway.queries.last.after, isNull);
    expect(find.text('New branch product'), findsOneWidget);
    expect(
      find.text('${_branch2.storeName} · ${_business.name}'),
      findsOneWidget,
    );
    expect(find.text('Old branch product'), findsNothing);

    oldProfile.complete('Late old branch name');
    oldRead.complete(ProductPage([_product('Late old branch product')], null));
    await tester.pumpAndSettle();
    expect(find.text('Late old branch product'), findsNothing);
    expect(find.textContaining('Late old branch name'), findsNothing);
    expect(gateway.profileReads, [_branch.id]);
    expect(find.text('New branch product'), findsOneWidget);
  });

  group('enlarged Lao Category picker', () {
    setUpAll(() async {
      final loader = FontLoader('packages/pos_design_system/NotoSansLao')
        ..addFont(
          rootBundle.load(
            'packages/pos_design_system/assets/fonts/NotoSansLao.ttf',
          ),
        );
      await loader.load();
    });

    for (final width in [320.0, 390.0]) {
      testWidgets('wraps menu and selected category at ${width.toInt()} dp', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        const spicy = 'ອາຫານພື້ນເມືອງລາວ ເມນູພິເສດ ເຜັດ';
        const mild = 'ອາຫານພື້ນເມືອງລາວ ເມນູພິເສດ ບໍ່ເຜັດ';
        final gateway = _ProductGateway()
          ..signedIn = true
          ..selected = _branch.id
          ..categories = const [
            ProductCategory('spicy', spicy),
            ProductCategory('mild', mild),
          ];
        await tester.pumpWidget(OwnerApp(gateway: gateway));
        await tester.pumpAndSettle();

        final field = find.byWidgetPredicate(
          (widget) =>
              widget is InputDecorator &&
              widget.decoration.labelText == 'ໝວດໝູ່',
        );
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        expect(tester.getSize(field).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(field).height, greaterThanOrEqualTo(48));
        await tester.tap(field);
        await tester.pumpAndSettle();

        void expectWrapped(Finder label) {
          expect(label, findsOneWidget);
          final paragraph = tester.renderObject<RenderParagraph>(label);
          final size = paragraph.size;
          expect(paragraph.didExceedMaxLines, isFalse);
          expect(
            paragraph.getMaxIntrinsicWidth(double.infinity),
            greaterThan(size.width),
          );
          expect(
            size.height,
            greaterThanOrEqualTo(paragraph.getMinIntrinsicHeight(size.width)),
          );
        }

        for (final name in [spicy, mild]) {
          final label = find.text(name).hitTestable();
          expectWrapped(label);
          final item = find.ancestor(
            of: label,
            matching: find.byType(DropdownMenuItem<String>),
          );
          expect(tester.getSize(item).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(item).height, greaterThanOrEqualTo(48));
        }

        await tester.tap(find.text(mild).hitTestable());
        await tester.pumpAndSettle();
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        expectWrapped(
          find.descendant(of: field, matching: find.text(mild)).hitTestable(),
        );
        expect(gateway.queries, hasLength(2));
        expect(gateway.queries.last.category, 'mild');
        expect(gateway.queries.last.after, isNull);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
