import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_app.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/catalog/owner_catalog_configuration.dart';
import 'package:pos_backoffice/products/owner_product_basic_draft.dart';
import 'package:pos_backoffice/products/owner_product_catalog.dart';
import 'package:pos_backoffice/products/owner_product_detail.dart';
import 'package:pos_backoffice/products/owner_product_route.dart';
import 'package:pos_backoffice/products/owner_products.dart';
import 'package:pos_backoffice/stations/owner_station_inventory.dart';
import 'package:pos_backoffice/stations/owner_station_routes.dart';
import 'package:pos_design_system/pos_design_system.dart';

const _business = OwnerBusiness('tenant-fixture', 'Fixture business');
const _original = OwnerStore(
  (tenantId: 'tenant-fixture', storeId: 'branch-a'),
  'Fixture business',
  'Original branch',
);
const _replacement = OwnerStore(
  (tenantId: 'tenant-fixture', storeId: 'branch-b'),
  'Fixture business',
  'Replacement branch',
);
const _heading = 'ລາຍລະອຽດສິນຄ້າ';
const _back = 'ກັບຫາລາຍການ';

ProductSettings _detail(
  String name, {
  String id = 'curry',
  int groups = 1,
  int? override = 0,
}) => ProductSettings(
  id: id,
  name: name,
  sku: 'fixture-curry',
  barcode: '010409',
  categoryId: 'prepared-food',
  basePriceLak: 25000,
  hasImage: true,
  modifierGroupIds: [for (var i = 1; i <= groups; i++) 'modifier-$i'],
  archived: true,
  version: 7,
  branch: BranchProductSettings(
    version: 2,
    available: false,
    priceOverrideLak: override,
  ),
);

class _Gateway extends Fake
    implements OwnerGateway, OwnerProductReader, OwnerProductDetailReader {
  StoreRef selected = _original.id;
  final productReads = <String>[];
  final groupReads = <String>[];
  final categoryNameReads = <String>[];
  Future<String> Function(String)? categoryNameResponse;
  Future<String> Function(String)? groupNameResponse;
  Future<ProductSettings> Function(String)? response;
  Future<ProductCategoryPage> Function(String?)? categoryResponse;

  @override
  bool get signOutPending => false;

  @override
  Future<OwnerIdentity> identity() async =>
      OwnerIdentity('fixture-owner', selected);

  @override
  Future<OwnerBusinessPage> businesses({String? after}) async =>
      const OwnerBusinessPage([_business], null);

  @override
  Future<OwnerStorePage> stores(
    OwnerBusiness business, {
    String? after,
  }) async => const OwnerStorePage([_original, _replacement], null);

  @override
  Future<OwnerIdentity> selectStore(StoreRef store) async {
    selected = store;
    return identity();
  }

  List<ProductRow> products = const [
    ProductRow(
      id: 'curry',
      name: 'Fixture curry',
      sku: 'fixture-curry',
      category: 'prepared-food',
      effectivePrice: 0,
      branchVersion: 2,
      archived: true,
      available: false,
    ),
    ProductRow(
      id: 'noodles',
      name: 'Fixture noodles',
      sku: 'fixture-noodles',
      category: 'prepared-food',
      effectivePrice: 10000,
      branchVersion: 0,
      archived: false,
      available: true,
    ),
  ];
  final listReads = <ProductQuery>[];

  @override
  Future<ProductPage> readProducts(ProductQuery query) async {
    listReads.add(query);
    return ProductPage(products, null);
  }

  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) async {
    if (categoryResponse case final read?) return read(after);
    return const ProductCategoryPage([
      ProductCategory('prepared-food', 'Prepared food', archived: false),
      ProductCategory('drinks', 'Drinks fixture', archived: true),
    ], null);
  }

  @override
  Future<ProductSettings> readProductDetail(String id) {
    productReads.add(id);
    if (response case final load?) return load(id);
    return Future.value(_detail('Fixture details'));
  }

  @override
  Future<String> readProductCategoryName(String id) async {
    categoryNameReads.add(id);
    if (categoryNameResponse case final read?) return read(id);
    return 'Prepared food';
  }

  @override
  Future<String> readModifierGroupName(String id) async {
    groupReads.add(id);
    if (groupNameResponse case final read?) return read(id);
    return 'Group $id';
  }
}

class _ModifierGateway extends _Gateway
    implements OwnerModifierGroupDetailReader {
  final detailReads = <String>[];
  Future<ModifierGroupSettings> Function(String)? detailResponse;

  @override
  Future<ModifierGroupSettings> readModifierGroupDetails(String id) async {
    detailReads.add(id);
    if (detailResponse case final read?) return read(id);
    return _modifierDetails(id);
  }
}

ModifierGroupSettings _modifierDetails(String id) => ModifierGroupSettings(
  id,
  'Current $id',
  3,
  minSelect: 0,
  maxSelect: 2,
  options: const [
    ModifierOptionSettings('a', 'Free fixture option', 0, true),
    ModifierOptionSettings('b', 'Retired fixture option', -2000, false),
    ModifierOptionSettings('c', 'Extra fixture option', 5000, true),
  ],
);

class _RouteGateway extends _Gateway implements OwnerProductRouteReader {
  final routeReads = <(String, String)>[];

  @override
  Future<ProductRoutePreview> readProductRoute(
    String productId,
    String categoryId,
  ) async {
    routeReads.add((productId, categoryId));
    if (routeReads.length == 2) {
      throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    }
    return const ProductRoutePreview(
      ProductRouteSource.category,
      ProductRouteState.station,
      stationName: 'Fixture kitchen',
      stationId: 'kitchen',
      version: 4,
    );
  }
}

class _StationDraftGateway extends _Gateway
    implements OwnerStationRoutesReader, OwnerStationInventoryReader {
  int routeReads = 0;
  int stationReads = 0;
  bool failRoutes = true;

  @override
  Future<List<ConfiguredRoute>> readStationRoutes() async {
    routeReads++;
    if (failRoutes) throw StateError('Synthetic route read failure');
    return const [
      ConfiguredRoute(
        RouteTargetKind.product,
        'curry',
        ConfiguredRouteKind.noProduction,
        3,
      ),
      ConfiguredRoute(
        RouteTargetKind.category,
        'prepared-food',
        ConfiguredRouteKind.station,
        2,
        stationId: 'kitchen',
        stationName: 'Fixture kitchen',
      ),
      ConfiguredRoute(
        RouteTargetKind.category,
        'drinks',
        ConfiguredRouteKind.inactiveStation,
        2,
        stationId: 'bar',
        stationName: 'Fixture bar',
      ),
    ];
  }

  @override
  Future<String> readRouteTargetName(ConfiguredRoute route) async => route.id;

  @override
  Future<List<StationInventoryRow>> readStations() async {
    stationReads++;
    return const [
      StationInventoryRow(
        id: 'kitchen',
        name: 'Fixture kitchen',
        iconKey: 'kitchen',
        targetSeconds: 300,
        kdsEnabled: true,
        active: true,
        version: 1,
      ),
      StationInventoryRow(
        id: 'bar',
        name: 'Fixture bar',
        iconKey: 'bar',
        targetSeconds: 120,
        kdsEnabled: true,
        active: false,
        version: 1,
      ),
    ];
  }
}

Future<void> _desktop(WidgetTester tester, _Gateway gateway) async {
  tester.view.physicalSize = const Size(1280, 950);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(OwnerApp(gateway: gateway));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('B03 station draft keeps selected-branch routing local', (
    tester,
  ) async {
    final gateway = _StationDraftGateway();
    await _desktop(tester, gateway);

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    final opener = find.byKey(const ValueKey('open-product-station-draft'));
    final choices = find.byKey(const ValueKey('product-station-choice'));
    final proposal = find.byKey(const ValueKey('product-station-proposal'));
    final discard = find.byKey(const ValueKey('product-discard-draft'));
    final baseline = find.byKey(const ValueKey('product-station-baseline'));
    final category = find.byKey(const ValueKey('product-station-category'));
    final enter = find.text('ຮ່າງແກ້ໄຂ');
    await tap(find.widgetWithText(TextButton, 'Fixture curry'));
    await tap(enter);
    expect(gateway.routeReads, 0);
    expect(gateway.stationReads, 0);
    await tap(opener);
    expect(choices, findsNothing);
    expect(find.text('ໂຫຼດບໍ່ສຳເລັດ'), findsOneWidget);
    gateway.failRoutes = false;
    await tap(find.text('ລອງໃໝ່'));
    expect(gateway.routeReads, 2);
    expect(gateway.stationReads, 2);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('ເລືອກເສັ້ນທາງຮ່າງ'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
    expect(tester.widget<Text>(baseline).data, contains('ບໍ່ຕ້ອງຜະລິດ'));
    expect(tester.widget<Text>(category).data, contains('Fixture kitchen'));
    expect(
      tester
          .widget<DropdownButton<ProductStationDraft>>(choices)
          .items!
          .map((item) => item.value?.stationId)
          .whereType<String>(),
      ['kitchen'],
    );
    await tap(choices);
    await tap(find.text('Fixture kitchen').last);
    expect(tester.widget<Text>(proposal).data, contains('Fixture kitchen'));
    expect(discard, findsOneWidget);

    await tap(find.text('ກັບຫາລາຍລະອຽດ'));
    gateway.failRoutes = true;
    await tap(enter);
    expect(tester.widget<Text>(proposal).data, contains('kitchen'));
    expect(choices, findsNothing);
    gateway.failRoutes = false;
    await tap(find.text('ລອງໃໝ່'));
    expect(tester.widget<Text>(proposal).data, contains('Fixture kitchen'));
    final picker = find.byType(DropdownButtonFormField<String>);
    await tap(picker);
    await tap(find.text('Drinks fixture').last);
    expect(tester.widget<Text>(category).data, contains('Fixture bar'));
    await tap(choices);
    await tap(find.text('ໃຊ້ເສັ້ນທາງຕາມໝວດໝູ່').last);
    await tap(find.text('ກວດຮ່າງ'));
    expect(
      tester.widget<Text>(proposal).data,
      contains('ໃຊ້ເສັ້ນທາງຕາມໝວດໝູ່'),
    );
    expect(tester.widget<Text>(category).data, contains('Fixture bar'));
    expect(choices, findsNothing);
    await tap(discard);
    await tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('ລຶບແບບຮ່າງ'),
      ),
    );
    expect(find.text(_heading), findsOneWidget);
    await tap(enter);
    await tap(opener);
    expect(proposal, findsNothing);
    expect(discard, findsNothing);
    expect(tester.widget<Text>(baseline).data, contains('ບໍ່ຕ້ອງຜະລິດ'));
    expect(tester.widget<Text>(category).data, contains('Fixture kitchen'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'product name opens the read-only detail with independent prices and statuses',
    (tester) async {
      final gateway = _Gateway()
        ..response = (_) async => _detail('Fixture details', groups: 7);
      await _desktop(tester, gateway);

      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();

      expect(gateway.productReads, ['curry']);
      expect(find.text(_heading), findsOneWidget);
      for (final value in [
        'Fixture details',
        'fixture-curry',
        '010409',
        'Prepared food',
        '25.000 ₭',
        '0 ₭',
        'ໃຊ້ລາຄາສະເພາະສາຂາ',
        'ມີຮູບແນບ',
        'ເກັບໄວ້',
        'ໝົດ',
        '7',
        '2',
        'Group modifier-1',
      ]) {
        expect(find.text(value), findsOneWidget);
      }
      expect(find.text('ບັນທຶກ'), findsNothing);
      expect(gateway.groupReads, List.generate(6, (i) => 'modifier-${i + 1}'));
      await tester.tap(find.text('ເບິ່ງເພີ່ມ'));
      await tester.pumpAndSettle();
      expect(gateway.groupReads.last, 'modifier-7');
      expect(find.text('Group modifier-7'), findsOneWidget);

      await tester.tap(find.text(_back));
      await tester.pumpAndSettle();
      expect(find.text(_heading), findsNothing);
      expect(find.text('Fixture curry'), findsOneWidget);
    },
  );

  testWidgets(
    'assigned modifier details read on demand, retry independently, and close safely',
    (tester) async {
      final pending = Completer<ModifierGroupSettings>();
      final gateway = _ModifierGateway()
        ..response = (_) async => _detail('Fixture details', groups: 2);
      gateway.detailResponse = (id) async {
        if (id == 'modifier-1' && gateway.detailReads.length == 1) {
          throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
        }
        if (id == 'modifier-2') return pending.future;
        return _modifierDetails(id);
      };
      await _desktop(tester, gateway);
      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      expect(gateway.groupReads, ['modifier-1', 'modifier-2']);
      expect(gateway.detailReads, isEmpty);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(
        find.byKey(const ValueKey(('view-product-modifier', 'modifier-1'))),
      );
      expect(gateway.detailReads, ['modifier-1']);
      expect(find.text('Group modifier-2'), findsOneWidget);
      expect(find.text('ລອງໃໝ່'), findsOneWidget);
      await tap(find.text('ລອງໃໝ່'));
      for (final label in [
        'ຊື່ປັດຈຸບັນ: Current modifier-1',
        'ເລືອກ 0–2',
        'ສະບັບ: 3',
        'Free fixture option',
        'Retired fixture option',
        '-2.000 ₭',
        'Extra fixture option',
        '5.000 ₭',
        'ບໍ່ໃຊ້ງານ',
      ]) {
        expect(find.text(label), findsWidgets);
      }
      expect(gateway.detailReads, ['modifier-1', 'modifier-1']);
      expect(gateway.productReads, ['curry']);
      final viewSecond = find.byKey(
        const ValueKey(('view-product-modifier', 'modifier-2')),
      );
      await tester.ensureVisible(viewSecond);
      await tester.pumpAndSettle();
      await tester.tap(viewSecond);
      await tester.pump();
      expect(gateway.detailReads, ['modifier-1', 'modifier-1', 'modifier-2']);
      final closeSecond = find.byKey(
        const ValueKey(('close-product-modifier', 'modifier-2')),
      );
      await tester.ensureVisible(closeSecond);
      await tester.pump();
      await tester.tap(closeSecond);
      await tester.pump();
      pending.complete(_modifierDetails('modifier-2'));
      await tester.pumpAndSettle();
      expect(find.text('ຊື່ປັດຈຸບັນ: Current modifier-2'), findsNothing);
      expect(find.text('ຊື່ປັດຈຸບັນ: Current modifier-1'), findsOneWidget);
      await tap(
        find.byKey(const ValueKey(('close-product-modifier', 'modifier-1'))),
      );
      expect(find.text('Retired fixture option'), findsNothing);
      expect(find.text('Group modifier-1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('price source distinguishes no override from equal override', (
    tester,
  ) async {
    final gateway = _Gateway()
      ..response = (_) async => _detail('Base detail', override: null);
    await _desktop(tester, gateway);
    final row = find.widgetWithText(TextButton, 'Fixture curry');
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('ໃຊ້ລາຄາພື້ນຖານ'), findsOneWidget);
    expect(find.text('ໃຊ້ລາຄາສະເພາະສາຂາ'), findsNothing);
    await tester.tap(find.text(_back));
    await tester.pumpAndSettle();

    gateway.response = (_) async => _detail('Equal override', override: 25000);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('ໃຊ້ລາຄາສະເພາະສາຂາ'), findsOneWidget);
    expect(find.text('ໃຊ້ລາຄາພື້ນຖານ'), findsNothing);
    expect(find.text('25.000 ₭'), findsNWidgets(2));
  });

  testWidgets('product retry contains immediate read failures', (tester) async {
    final gateway = _Gateway();
    const failure = OwnerAuthFailure(OwnerAuthIssue.unavailable);
    gateway.response = (_) => switch (gateway.productReads.length) {
      1 || 3 => Future<ProductSettings>.error(failure),
      2 => throw failure,
      _ => Future.value(_detail('Recovered product')),
    };
    await _desktop(tester, gateway);
    await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
    await tester.pumpAndSettle();
    final retry = find.text('ລອງໃໝ່');
    expect(retry, findsOneWidget);

    for (var attempt = 2; attempt <= 3; attempt++) {
      await tester.tap(retry);
      // Deliver the failed retry before a new frame can subscribe.
      await tester.idle();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(retry, findsOneWidget);
      expect(gateway.productReads, List.filled(attempt, 'curry'));
    }

    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('Recovered product'), findsOneWidget);
    expect(retry, findsNothing);
    expect(gateway.productReads, List.filled(4, 'curry'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed reference names retry independently in the detail', (
    tester,
  ) async {
    final gateway = _Gateway();
    gateway.categoryNameResponse = (_) async {
      if (gateway.categoryNameReads.length <= 2) {
        throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
      }
      return 'Recovered category';
    };
    gateway.groupNameResponse = (_) async {
      if (gateway.groupReads.length == 1) {
        throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
      }
      return 'Recovered group';
    };
    await _desktop(tester, gateway);
    await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
    await tester.pumpAndSettle();
    expect(find.text('ລະຫັດ · prepared-food'), findsOneWidget);
    expect(find.text('ລະຫັດ · modifier-1'), findsOneWidget);

    final categoryRetry = find.byKey(
      const ValueKey(('retry-reference', 'prepared-food')),
    );
    await tester.ensureVisible(categoryRetry);
    await tester.pumpAndSettle();
    await tester.tap(categoryRetry);
    await tester.idle();
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('ລະຫັດ · prepared-food'), findsOneWidget);
    expect(find.text('ລະຫັດ · modifier-1'), findsOneWidget);
    expect(gateway.groupReads, ['modifier-1']);
    expect(gateway.productReads, ['curry']);

    await tester.tap(categoryRetry);
    await tester.pumpAndSettle();
    expect(find.text('Recovered category'), findsOneWidget);
    expect(gateway.groupReads, ['modifier-1']);
    expect(find.text('ລະຫັດ · modifier-1'), findsOneWidget);

    final groupRetry = find.byKey(
      const ValueKey(('retry-reference', 'modifier-1')),
    );
    await tester.ensureVisible(groupRetry);
    await tester.pumpAndSettle();
    await tester.tap(groupRetry);
    await tester.pumpAndSettle();
    expect(find.text('Recovered group'), findsOneWidget);
    expect(gateway.categoryNameReads, List.filled(3, 'prepared-food'));
    expect(gateway.groupReads, ['modifier-1', 'modifier-1']);
    expect(gateway.productReads, ['curry']);
    expect(find.text('ໂຫຼດຊື່ຄືນ'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('product route reads only on demand and can refresh or retry', (
    tester,
  ) async {
    final gateway = _RouteGateway();
    await _desktop(tester, gateway);
    await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
    await tester.pumpAndSettle();
    expect(gateway.routeReads, isEmpty);
    final view = find.text('ເບິ່ງຈຸດຜະລິດ');
    await tester.ensureVisible(view);
    await tester.pumpAndSettle();
    await tester.tap(view);
    await tester.pumpAndSettle();
    expect(gateway.routeReads, [('curry', 'prepared-food')]);
    expect(find.text('Fixture kitchen'), findsOneWidget);
    expect(find.text('ຕາມໝວດໝູ່'), findsOneWidget);
    final refresh = find.text('ໂຫຼດຈຸດຜະລິດຄືນ');
    await tester.ensureVisible(refresh);
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('Fixture kitchen'), findsNothing);
    expect(find.text('ໂຫຼດບໍ່ສຳເລັດ'), findsOneWidget);
    expect(gateway.routeReads, List.filled(2, ('curry', 'prepared-food')));
    expect(tester.takeException(), isNull);
    final retry = find.text('ລອງໃໝ່');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('Fixture kitchen'), findsOneWidget);
    expect(gateway.routeReads, List.filled(3, ('curry', 'prepared-food')));
    expect(gateway.productReads, ['curry']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'closing a detail ignores its pending result before opening another product',
    (tester) async {
      final pending = Completer<ProductSettings>();
      final gateway = _Gateway()
        ..response = (id) async =>
            id == 'curry' ? pending.future : _detail('Other detail');
      await _desktop(tester, gateway);

      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Fixture noodles'));
      await tester.pumpAndSettle();

      pending.complete(_detail('Late curry details'));
      await tester.pumpAndSettle();
      expect(gateway.productReads, ['curry', 'noodles']);
      expect(find.text('Late curry details'), findsNothing);
      expect(find.text('Other detail'), findsOneWidget);
    },
  );

  testWidgets(
    'a branch switch discards pending detail even for the same product ID',
    (tester) async {
      final pending = Completer<ProductSettings>();
      final gateway = _Gateway();
      gateway.response = (_) async => gateway.selected == _original.id
          ? pending.future
          : _detail('Replacement detail');
      await _desktop(tester, gateway);

      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pump();
      await tester.tap(find.text('ປ່ຽນສາຂາ'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_business.name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_replacement.storeName));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      pending.complete(_detail('Obsolete branch detail'));
      await tester.pumpAndSettle();
      expect(gateway.productReads, ['curry', 'curry']);
      expect(find.text('Replacement detail'), findsOneWidget);
      expect(find.text('Obsolete branch detail'), findsNothing);
    },
  );

  testWidgets(
    'detail load error can be retried without leaving the selected branch',
    (tester) async {
      final gateway = _Gateway();
      gateway.response = (_) async {
        if (gateway.productReads.length == 1) {
          throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
        }
        return _detail('Recovered details');
      };
      await _desktop(tester, gateway);
      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      expect(find.text('ໂຫຼດບໍ່ສຳເລັດ'), findsOneWidget);
      await tester.tap(find.text('ລອງໃໝ່'));
      await tester.pumpAndSettle();
      expect(gateway.selected, _original.id);
      expect(gateway.productReads, ['curry', 'curry']);
      expect(find.text('Recovered details'), findsOneWidget);
    },
  );
  testWidgets('narrow Owner catalog opens a readable detail at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final gateway = _Gateway();
    await tester.pumpWidget(OwnerApp(gateway: gateway));
    await tester.pumpAndSettle();

    final action = find.widgetWithText(TextButton, 'Fixture curry');
    final viewport = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      action.hitTestable(),
      200,
      scrollable: viewport,
    );
    await tester.tap(action);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('25.000 ₭').hitTestable(),
      200,
      scrollable: viewport,
    );
    expect(find.text(_heading), findsOneWidget);
    expect(find.text('Fixture details'), findsOneWidget);
    expect(find.text('25.000 ₭'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'Product draft keeps all five inputs after failed review and reopening',
    (tester) async {
      final gateway = _Gateway();
      await _desktop(tester, gateway);
      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Draft curry');
      await tester.enterText(fields.at(1), '  DRAFT-SKU  ');
      await tester.enterText(fields.at(2), '007');
      await tester.enterText(fields.at(3), '12.50');
      await tester.tap(find.text('Prepared food'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Drinks fixture').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ກວດຮ່າງ'));
      await tester.pumpAndSettle();
      expect(find.text('ໃສ່ຈຳນວນກີບເຕັມ'), findsOneWidget);
      expect(find.text('Draft curry'), findsOneWidget);
      expect(find.text('  DRAFT-SKU  '), findsOneWidget);
      expect(find.text('007'), findsOneWidget);
      expect(find.text('12.50'), findsOneWidget);
      expect(find.text('Drinks fixture'), findsOneWidget);

      await tester.enterText(fields.at(3), '0');
      await tester.tap(find.text('ກວດຮ່າງ'));
      await tester.pumpAndSettle();
      expect(find.text('0 ₭'), findsOneWidget);
      expect(find.text('draft-sku'), findsOneWidget);
      expect(find.text('  DRAFT-SKU  '), findsNothing);
      expect(find.text('ໝວດໝູ່ຖືກເກັບໄວ້'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);

      await tester.tap(find.text('ກັບຫາລາຍລະອຽດ'));
      await tester.pumpAndSettle();
      expect(find.text('Fixture details'), findsOneWidget);
      expect(find.text('Draft curry'), findsNothing);
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      expect(find.text('Draft curry'), findsOneWidget);
      expect(find.text('  DRAFT-SKU  '), findsOneWidget);
      expect(find.text('007'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      expect(find.text('Drinks fixture'), findsOneWidget);
    },
  );
  testWidgets(
    'selected off-page category is unresolved through a read failure',
    (tester) async {
      var failed = false;
      final gateway = _Gateway()
        ..categoryResponse = (after) async {
          if (after == null) {
            return const ProductCategoryPage([
              ProductCategory('drinks', 'Other category', archived: false),
            ], 'drinks');
          }
          if (!failed) {
            failed = true;
            throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
          }
          return const ProductCategoryPage([
            ProductCategory('prepared-food', 'Prepared food', archived: false),
          ], null);
        };
      await _desktop(tester, gateway);
      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      expect(find.text('ໂຫຼດໝວດໝູ່ເພີ່ມເພື່ອກວດສອບ'), findsOneWidget);
      expect(find.text('prepared-food'), findsNothing);
      await tester.tap(find.text('ໝວດໝູ່ເພີ່ມ'));
      await tester.pumpAndSettle();
      expect(find.text('ໂຫຼດໝວດໝູ່ບໍ່ສຳເລັດ'), findsOneWidget);
      await tester.tap(find.text('ໂຫຼດໝວດໝູ່ຄືນ'));
      await tester.pumpAndSettle();
      expect(find.text('Prepared food'), findsOneWidget);
      expect(find.text('ໝວດໝູ່ຍັງໃຊ້ງານ'), findsOneWidget);
    },
  );

  group('enlarged Lao product card names', () {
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
      testWidgets('shows distinguishing product names at ${width.toInt()} dp', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        const prefix =
            'ເຂົ້າປຸ້ນນ້ຳແຈ່ວ ສູດເຮືອນ ພ້ອມຜັກສົດແລະຊີ້ນໄກ່ '
            'ເມນູພິເສດຂອງຮ້ານ ສຳລັບມື້ທ່ຽງ ພ້ອມເຄື່ອງຄຽງ';
        const spicy = '$prefix ເຜັດ';
        const mild = '$prefix ບໍ່ເຜັດ';
        const query = 'ເຂົ້າປຸ້ນ';
        final gateway = _Gateway()
          ..products = const [
            ProductRow(
              id: 'spicy',
              name: spicy,
              sku: 'noodle-spicy',
              category: 'prepared-food',
              effectivePrice: 25000,
              branchVersion: 0,
              archived: false,
              available: true,
            ),
            ProductRow(
              id: 'mild',
              name: mild,
              sku: 'noodle-mild',
              category: 'prepared-food',
              effectivePrice: 25000,
              branchVersion: 0,
              archived: false,
              available: true,
            ),
          ]
          ..response = (id) async => _detail('Details for $id', id: id);
        await tester.pumpWidget(OwnerApp(gateway: gateway));
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        await tester.enterText(field, query);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(gateway.listReads, hasLength(2));
        expect(gateway.listReads.last.search, query);

        final viewport = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        for (final name in [spicy, mild]) {
          final action = find.widgetWithText(TextButton, name);
          await tester.scrollUntilVisible(
            action.hitTestable(),
            200,
            scrollable: viewport,
          );
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(name),
          );
          final size = paragraph.size;
          final capped = TextPainter(
            text: paragraph.text,
            textDirection: paragraph.textDirection,
            textScaler: paragraph.textScaler,
            maxLines: 2,
            ellipsis: '…',
          )..layout(maxWidth: size.width);
          addTearDown(capped.dispose);
          expect(capped.didExceedMaxLines, isTrue);
          expect(paragraph.didExceedMaxLines, isFalse);
          expect(size.height, greaterThan(capped.height));
          expect(
            size.height,
            greaterThanOrEqualTo(paragraph.getMinIntrinsicHeight(size.width)),
          );
          expect(tester.getSize(action).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
        }

        await tester.tap(find.widgetWithText(TextButton, mild).hitTestable());
        await tester.pumpAndSettle();
        expect(gateway.productReads, ['mild']);
        expect(find.text('Details for mild'), findsOneWidget);

        final back = find.text(_back);
        await tester.ensureVisible(back);
        await tester.pumpAndSettle();
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(find.text(spicy), findsOneWidget);
        expect(find.text(mild), findsOneWidget);
        expect(find.text('noodle-spicy'), findsOneWidget);
        expect(find.text('noodle-mild'), findsOneWidget);
        expect(tester.widget<TextField>(field).controller?.text, query);
        expect(gateway.listReads, hasLength(2));
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets(
    'B03 local product draft discard confirms cancel, restores latest baseline on reopen, and keeps other drafts intact',
    (tester) async {
      var curryDetail = _detail('Fixture details', id: 'curry');
      final noodlesDetail = ProductSettings(
        id: 'noodles',
        name: 'Fixture noodles detail',
        sku: 'fixture-noodles',
        barcode: null,
        categoryId: 'prepared-food',
        basePriceLak: 10000,
        hasImage: false,
        modifierGroupIds: const [],
        archived: false,
        version: 3,
        branch: const BranchProductSettings(
          version: 1,
          available: true,
          priceOverrideLak: null,
        ),
      );
      final gateway = _Gateway()
        ..response = (id) async => id == 'curry' ? curryDetail : noodlesDetail;
      await _desktop(tester, gateway);

      final discardButton = find.byKey(const ValueKey('product-discard-draft'));
      final dialogConfirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('ລຶບແບບຮ່າງ'),
      );

      // Unchanged form does not offer discard; editing enables it, reverting clears it.
      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      expect(discardButton, findsNothing);

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Draft curry');
      await tester.pumpAndSettle();
      expect(discardButton, findsOneWidget);

      await tester.enterText(fields.at(0), 'Fixture details');
      await tester.pumpAndSettle();
      expect(discardButton, findsNothing);

      // Edit curry, go Back to details (must retain draft), then edit noodles too.
      await tester.enterText(fields.at(0), 'Draft curry');
      await tester.enterText(fields.at(1), 'DRAFT-CURRY');
      await tester.enterText(fields.at(2), '007');
      await tester.enterText(fields.at(3), '42000');
      await tester.tap(find.text('Prepared food'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Drinks fixture').last);
      await tester.pumpAndSettle();
      expect(discardButton, findsOneWidget);

      await tester.tap(find.text('ກັບຫາລາຍລະອຽດ'));
      await tester.pumpAndSettle();
      expect(find.text('Fixture details'), findsOneWidget);
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      expect(find.text('Draft curry'), findsOneWidget);
      expect(find.text('42000'), findsOneWidget);
      expect(discardButton, findsOneWidget);

      await tester.tap(find.text('ກັບຫາລາຍລະອຽດ'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_back));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Fixture noodles'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'Draft noodles');
      await tester.enterText(find.byType(TextFormField).at(3), '19500');
      await tester.pumpAndSettle();
      await tester.tap(find.text('ກັບຫາລາຍລະອຽດ'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_back));
      await tester.pumpAndSettle();

      // Advance curry's server baseline before reopening curry's retained draft.
      curryDetail = ProductSettings(
        id: 'curry',
        name: 'Updated server curry',
        sku: 'server-curry-v8',
        barcode: '998877',
        categoryId: 'prepared-food',
        basePriceLak: 55000,
        hasImage: true,
        modifierGroupIds: const ['modifier-1'],
        archived: false,
        version: 8,
        branch: const BranchProductSettings(
          version: 3,
          available: true,
          priceOverrideLak: null,
        ),
      );

      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      expect(find.text('Updated server curry'), findsOneWidget);
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      expect(find.text('Draft curry'), findsOneWidget);
      expect(find.text('ສິນຄ້າຖືກປ່ຽນຫຼັງຈາກເລີ່ມຮ່າງ.'), findsOneWidget);
      expect(discardButton, findsOneWidget);

      // Cancel discard keeps all edits in place.
      await tester.tap(discardButton);
      await tester.pumpAndSettle();
      expect(find.text('ລຶບແບບຮ່າງ?'), findsOneWidget);
      expect(
        find.text('ລຶບສະເພາະແບບຮ່າງນີ້ · ບໍ່ປ່ຽນຂໍ້ມູນໃນເຊີບເວີ'),
        findsOneWidget,
      );
      await tester.tap(find.text('ຍົກເລີກ'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Draft curry'), findsOneWidget);
      expect(find.text('DRAFT-CURRY'), findsOneWidget);
      expect(find.text('007'), findsOneWidget);
      expect(find.text('42000'), findsOneWidget);
      expect(find.text('Drinks fixture'), findsOneWidget);

      // Confirm discard from local review returns to detail read and restores latest baseline.
      await tester.tap(find.text('ກວດຮ່າງ'));
      await tester.pumpAndSettle();
      expect(find.text('42.000 ₭'), findsOneWidget);
      expect(discardButton, findsOneWidget);
      final readsBeforeDiscard = gateway.productReads.length;
      await tester.tap(discardButton);
      await tester.pumpAndSettle();
      await tester.tap(dialogConfirm);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(_heading), findsOneWidget);
      expect(find.text('Updated server curry'), findsOneWidget);
      expect(find.text('55.000 ₭'), findsWidgets);
      expect(find.text('Draft curry'), findsNothing);
      expect(gateway.productReads.length, readsBeforeDiscard + 1);
      expect(gateway.productReads.last, 'curry');

      // Reopening curry uses the fresh server baseline with no stale warning or discard button.
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      expect(find.text('Updated server curry'), findsOneWidget);
      expect(find.text('server-curry-v8'), findsOneWidget);
      expect(find.text('998877'), findsOneWidget);
      expect(find.text('55000'), findsOneWidget);
      expect(find.text('Prepared food'), findsOneWidget);
      expect(find.text('Draft curry'), findsNothing);
      expect(find.text('ສິນຄ້າຖືກປ່ຽນຫຼັງຈາກເລີ່ມຮ່າງ.'), findsNothing);
      expect(discardButton, findsNothing);

      // Noodles draft stayed completely intact.
      await tester.tap(find.text('ກັບຫາລາຍລະອຽດ'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_back));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Fixture noodles'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      expect(find.text('Draft noodles'), findsOneWidget);
      expect(find.text('19500'), findsOneWidget);
      expect(discardButton, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B03 stale discard confirmation is ignored after hiding the page or switching branch',
    (tester) async {
      final gateway = _Gateway();
      final visible = ValueNotifier<bool>(true);
      final scope = ValueNotifier<StoreRef>(_original.id);
      addTearDown(visible.dispose);
      addTearDown(scope.dispose);

      Widget harness({required Locale locale}) => MaterialApp(
        locale: locale,
        supportedLocales: PosLocale.supported,
        localizationsDelegates: PosLocale.delegates,
        theme: PosTheme.build(PosBrand.forest, Brightness.light, locale),
        home: Scaffold(
          body: ValueListenableBuilder<StoreRef>(
            valueListenable: scope,
            builder: (context, currentScope, _) => ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (context, isVisible, _) => Offstage(
                offstage: !isVisible,
                child: TickerMode(
                  enabled: isVisible,
                  child: SingleChildScrollView(
                    child: OwnerProducts(
                      key: ValueKey(currentScope),
                      scope: currentScope,
                      reader: gateway,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      // Case 1: Page goes offstage (tab switch) while confirmation dialog is open.
      await tester.pumpWidget(harness(locale: const Locale('lo')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'Retained hidden draft',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('product-discard-draft')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      visible.value = false;
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('ລຶບແບບຮ່າງ'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      visible.value = true;
      await tester.pumpAndSettle();
      expect(find.text('Retained hidden draft'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('product-discard-draft')),
        findsOneWidget,
      );

      // Case 2: Branch scope switches (unmounts OwnerProducts) while dialog is open.
      await tester.tap(find.byKey(const ValueKey('product-discard-draft')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      scope.value = _replacement.id;
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('ລຶບແບບຮ່າງ'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Fixture curry'), findsOneWidget);
      expect(find.text('Retained hidden draft'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B03 local draft discard renders localized English and Thai confirmations',
    (tester) async {
      final gateway = _Gateway();
      for (final spec in const [
        (
          locale: Locale('en'),
          openDraft: 'Open edit draft',
          discard: 'Discard draft',
          title: 'Discard local draft?',
          body: 'Discard only this local draft. Server data is unchanged.',
          cancel: 'Cancel',
        ),
        (
          locale: Locale('th'),
          openDraft: 'เปิดฉบับร่างแก้ไข',
          discard: 'ทิ้งฉบับร่าง',
          title: 'ทิ้งฉบับร่าง?',
          body: 'ทิ้งเฉพาะฉบับร่างนี้ ข้อมูลเซิร์ฟเวอร์ไม่เปลี่ยน',
          cancel: 'ยกเลิก',
        ),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            locale: spec.locale,
            supportedLocales: PosLocale.supported,
            localizationsDelegates: PosLocale.delegates,
            theme: PosTheme.build(
              PosBrand.forest,
              Brightness.light,
              spec.locale,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: OwnerProducts(
                  key: ValueKey(spec.locale.languageCode),
                  scope: _original.id,
                  reader: gateway,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(spec.openDraft));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextFormField).at(0),
          'Edited draft',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('product-discard-draft')));
        await tester.pumpAndSettle();
        expect(find.text(spec.title), findsOneWidget);
        expect(find.text(spec.body), findsOneWidget);
        expect(find.text(spec.cancel), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(spec.discard),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text(spec.cancel));
        await tester.pumpAndSettle();
        expect(find.text('Edited draft'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'B03 local modifier assignment handles loading, error, empty, bounded paging, ordering, review, cancel, discard, and other drafts',
    (tester) async {
      final firstLoad = Completer<CatalogConfigurationPage>();
      var phase = 0;
      var page2Failed = false;
      const group1 = ModifierGroupSettings(
        'modifier-1',
        'Spice level',
        1,
        minSelect: 1,
        maxSelect: 1,
        options: [ModifierOptionSettings('o1', 'Medium', 0, true)],
      );
      const group2 = ModifierGroupSettings(
        'modifier-2',
        'Extra toppings',
        2,
        minSelect: 0,
        maxSelect: 2,
        options: [
          ModifierOptionSettings('o2', 'Egg', 5000, true),
          ModifierOptionSettings('o3', 'Cheese', 8000, true),
        ],
      );
      const group3 = ModifierGroupSettings(
        'modifier-3',
        'Ice level',
        1,
        minSelect: 0,
        maxSelect: 1,
        options: [ModifierOptionSettings('o4', 'Less ice', 0, true)],
      );

      final curryBaseline = _detail(
        'Fixture curry detail',
        id: 'curry',
        groups: 2,
      );
      final noodlesBaseline = ProductSettings(
        id: 'noodles',
        name: 'Fixture noodles detail',
        sku: 'fixture-noodles',
        barcode: null,
        categoryId: 'prepared-food',
        basePriceLak: 10000,
        hasImage: false,
        modifierGroupIds: const [],
        archived: false,
        version: 3,
        branch: const BranchProductSettings(
          version: 1,
          available: true,
          priceOverrideLak: null,
        ),
      );
      final gateway = _CatalogConfigGateway()
        ..response = (id) async =>
            id == 'curry' ? curryBaseline : noodlesBaseline;
      gateway.configResponse = (kind, after, limit) async {
        if (phase == 0) return firstLoad.future;
        if (phase == 1) {
          throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
        }
        if (phase == 2) {
          return const CatalogConfigurationPage([], null);
        }
        if (after == null) {
          return const CatalogConfigurationPage([group1], 'cursor-1');
        }
        if (!page2Failed) {
          page2Failed = true;
          throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
        }
        return const CatalogConfigurationPage([group2, group3], null);
      };

      await _desktop(tester, gateway);
      final discardButton = find.byKey(const ValueKey('product-discard-draft'));
      final dialogConfirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('ລຶບແບບຮ່າງ'),
      );

      Future<void> tapVisible(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ຮ່າງແກ້ໄຂ'));
      await tester.pump();

      // 1. Loading state preserves pre-assigned IDs without offering discard.
      expect(gateway.configReads, [
        (CatalogConfigurationKind.modifiers, null, 5),
      ]);
      expect(
        find.byKey(const ValueKey('product-modifier-unresolved-status')),
        findsOneWidget,
      );
      expect(find.text('ກຳລັງໂຫຼດກຸ່ມຕົວເລືອກທີ່ເລືອກ'), findsOneWidget);
      expect(
        find.text('1. ກຸ່ມຕົວເລືອກລໍຖ້າກວດສອບ · modifier-1'),
        findsOneWidget,
      );
      expect(
        find.text('2. ກຸ່ມຕົວເລືອກລໍຖ້າກວດສອບ · modifier-2'),
        findsOneWidget,
      );
      expect(discardButton, findsNothing);

      // 2. Error state preserves IDs and supports retry + 1-per-page restart.
      phase = 1;
      firstLoad.completeError(
        const OwnerAuthFailure(OwnerAuthIssue.unavailable),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('product-modifiers-error')),
        findsOneWidget,
      );
      expect(find.text('ໂຫຼດກຸ່ມຕົວເລືອກບໍ່ສຳເລັດ'), findsOneWidget);
      expect(find.text('ໂຫຼດກຸ່ມຕົວເລືອກທີ່ເລືອກບໍ່ສຳເລັດ'), findsOneWidget);

      phase = 2;
      await tapVisible(
        find.byKey(const ValueKey('product-modifiers-retry-single')),
      );
      expect(gateway.configReads.last, (
        CatalogConfigurationKind.modifiers,
        null,
        1,
      ));

      // 3. Empty business configuration shows clear empty state & preserves current IDs.
      expect(
        find.byKey(const ValueKey('product-modifiers-empty')),
        findsOneWidget,
      );
      expect(find.text('ຍັງບໍ່ມີກຸ່ມຕົວເລືອກໃນທຸລະກິດນີ້'), findsOneWidget);
      expect(find.text('ບໍ່ພົບບາງກຸ່ມຕົວເລືອກທີ່ເລືອກ'), findsOneWidget);
      expect(
        find.text('1. ກຸ່ມຕົວເລືອກລໍຖ້າກວດສອບ · modifier-1'),
        findsOneWidget,
      );

      // 4. Refresh loads bounded page 1 (resolves modifier-1; modifier-2 still off-page).
      phase = 3;
      await tapVisible(find.byKey(const ValueKey('product-modifiers-refresh')));
      expect(find.text('1. Spice level'), findsOneWidget);
      expect(
        find.text('2. ກຸ່ມຕົວເລືອກລໍຖ້າກວດສອບ · modifier-2'),
        findsOneWidget,
      );
      expect(
        find.text('ໂຫຼດກຸ່ມຕົວເລືອກເພີ່ມເພື່ອກວດສອບລາຍການທີ່ເລືອກ'),
        findsOneWidget,
      );

      // Page 2 fails once, then retry recovers modifier-2 & available modifier-3.
      await tapVisible(find.byKey(const ValueKey('product-modifiers-more')));
      expect(
        find.byKey(const ValueKey('product-modifiers-error')),
        findsOneWidget,
      );
      expect(find.text('1. Spice level'), findsOneWidget);

      await tapVisible(find.byKey(const ValueKey('product-modifiers-retry')));
      expect(find.text('1. Spice level'), findsOneWidget);
      expect(find.text('2. Extra toppings'), findsOneWidget);
      expect(find.text('Ice level'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('product-modifier-unresolved-status')),
        findsNothing,
      );
      expect(discardButton, findsNothing);

      // 5. Modifier-only edits enable discard; reverting back to baseline hides discard.
      await tapVisible(
        find.byKey(const ValueKey(('product-modifier-add', 'modifier-3'))),
      );
      expect(find.text('3. Ice level'), findsOneWidget);
      expect(find.text('ເລືອກແລ້ວ 3 ກຸ່ມ · ແບບຮ່າງເທົ່ານັ້ນ'), findsOneWidget);
      expect(discardButton, findsOneWidget);

      await tapVisible(
        find.byKey(const ValueKey(('product-modifier-remove', 'modifier-3'))),
      );
      expect(find.text('3. Ice level'), findsNothing);
      expect(discardButton, findsNothing);

      // Reorder + add + edit name, then verify review & Keep editing.
      await tapVisible(
        find.byKey(const ValueKey(('product-modifier-down', 'modifier-1'))),
      );
      expect(find.text('1. Extra toppings'), findsOneWidget);
      expect(find.text('2. Spice level'), findsOneWidget);
      expect(discardButton, findsOneWidget);

      await tapVisible(
        find.byKey(const ValueKey(('product-modifier-add', 'modifier-3'))),
      );
      await tester.ensureVisible(find.byType(TextFormField).at(0));
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'Draft curry with modifiers',
      );
      await tester.pumpAndSettle();

      await tapVisible(find.text('ກວດຮ່າງ'));
      expect(find.text('Draft curry with modifiers'), findsOneWidget);
      expect(find.text('1. Extra toppings'), findsOneWidget);
      expect(find.text('2. Spice level'), findsOneWidget);
      expect(find.text('3. Ice level'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('product-review-modifier-summary')),
        findsOneWidget,
      );
      expect(find.text('ບັນທຶກ'), findsNothing);

      await tapVisible(find.text('ແກ້ໄຂຕໍ່'));
      expect(find.text('Draft curry with modifiers'), findsOneWidget);
      expect(find.text('1. Extra toppings'), findsOneWidget);
      expect(find.text('3. Ice level'), findsOneWidget);

      // 6. Back to details retains modifier draft and other fields.
      await tapVisible(find.text('ກັບຫາລາຍລະອຽດ'));
      expect(find.text('Fixture curry detail'), findsOneWidget);
      await tapVisible(find.text('ຮ່າງແກ້ໄຂ'));
      await tapVisible(find.byKey(const ValueKey('product-modifiers-more')));
      expect(find.text('Draft curry with modifiers'), findsOneWidget);
      expect(find.text('1. Extra toppings'), findsOneWidget);
      expect(find.text('2. Spice level'), findsOneWidget);
      expect(find.text('3. Ice level'), findsOneWidget);

      // Edit another product's modifier draft too so discard isolation is proven.
      await tapVisible(find.text('ກັບຫາລາຍລະອຽດ'));
      await tapVisible(find.text(_back));
      await tester.tap(find.widgetWithText(TextButton, 'Fixture noodles'));
      await tester.pumpAndSettle();
      await tapVisible(find.text('ຮ່າງແກ້ໄຂ'));
      expect(find.text('ຍັງບໍ່ໄດ້ເລືອກກຸ່ມຕົວເລືອກ'), findsOneWidget);
      await tapVisible(
        find.byKey(const ValueKey(('product-modifier-add', 'modifier-1'))),
      );
      expect(find.text('1. Spice level'), findsOneWidget);
      expect(discardButton, findsOneWidget);
      await tapVisible(find.text('ກັບຫາລາຍລະອຽດ'));
      await tapVisible(find.text(_back));

      // 7. Reopen curry, cancel discard (keeps edits), then confirm discard.
      await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
      await tester.pumpAndSettle();
      await tapVisible(find.text('ຮ່າງແກ້ໄຂ'));
      await tapVisible(discardButton);
      await tester.tap(find.text('ຍົກເລີກ'));
      await tester.pumpAndSettle();
      expect(find.text('Draft curry with modifiers'), findsOneWidget);
      expect(
        find.text('1. ກຸ່ມຕົວເລືອກລໍຖ້າກວດສອບ · modifier-2'),
        findsOneWidget,
      );
      expect(find.text('2. Spice level'), findsOneWidget);

      final readsBeforeDiscard = gateway.productReads.length;
      await tapVisible(discardButton);
      await tester.tap(dialogConfirm);
      await tester.pumpAndSettle();
      expect(gateway.productReads.length, readsBeforeDiscard + 1);
      expect(gateway.productReads.last, 'curry');
      expect(find.text('Fixture curry detail'), findsOneWidget);

      // Reopen curry restores original server baseline order [modifier-1, modifier-2].
      await tapVisible(find.text('ຮ່າງແກ້ໄຂ'));
      await tapVisible(find.byKey(const ValueKey('product-modifiers-more')));
      expect(find.text('Fixture curry detail'), findsOneWidget);
      expect(find.text('1. Spice level'), findsOneWidget);
      expect(find.text('2. Extra toppings'), findsOneWidget);
      expect(find.text('Ice level'), findsOneWidget);
      expect(discardButton, findsNothing);

      // Noodles' local modifier draft remained untouched.
      await tapVisible(find.text('ກັບຫາລາຍລະອຽດ'));
      await tapVisible(find.text(_back));
      await tester.tap(find.widgetWithText(TextButton, 'Fixture noodles'));
      await tester.pumpAndSettle();
      await tapVisible(find.text('ຮ່າງແກ້ໄຂ'));
      expect(find.text('1. Spice level'), findsOneWidget);
      expect(discardButton, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B03 modifier-group assignment draft renders localized English and Thai states',
    (tester) async {
      const group = ModifierGroupSettings(
        'modifier-1',
        'Spice level',
        1,
        minSelect: 0,
        maxSelect: 1,
        options: [ModifierOptionSettings('o1', 'Mild', 0, true)],
      );
      for (final spec in const [
        (
          locale: Locale('en'),
          openDraft: 'Open edit draft',
          heading: 'Modifier groups',
          selectedSummary: '1 selected · local draft only',
          allSelected: 'All loaded modifier groups are selected',
          remove: 'Remove',
          emptySummary: 'No modifier groups assigned',
          availableHeader: 'Available modifier groups',
          add: 'Add group',
          review: 'Review draft',
        ),
        (
          locale: Locale('th'),
          openDraft: 'เปิดฉบับร่างแก้ไข',
          heading: 'กลุ่มตัวเลือก',
          selectedSummary: 'เลือกแล้ว 1 กลุ่ม · ฉบับร่างเท่านั้น',
          allSelected: 'เลือกครบทุกกลุ่มที่โหลดแล้ว',
          remove: 'นำออก',
          emptySummary: 'ยังไม่ได้เลือกกลุ่มตัวเลือก',
          availableHeader: 'กลุ่มตัวเลือกที่เพิ่มได้',
          add: 'เพิ่มกลุ่ม',
          review: 'ตรวจสอบฉบับร่าง',
        ),
      ]) {
        final gateway = _CatalogConfigGateway()
          ..configResponse = (_, _, _) async =>
              const CatalogConfigurationPage([group], null);
        await tester.pumpWidget(
          MaterialApp(
            locale: spec.locale,
            supportedLocales: PosLocale.supported,
            localizationsDelegates: PosLocale.delegates,
            theme: PosTheme.build(
              PosBrand.forest,
              Brightness.light,
              spec.locale,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: OwnerProducts(
                  key: ValueKey(('modifier-locale', spec.locale.languageCode)),
                  scope: _original.id,
                  reader: gateway,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Fixture curry'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(spec.openDraft));
        await tester.pumpAndSettle();

        expect(find.text(spec.heading), findsOneWidget);
        expect(find.text(spec.selectedSummary), findsOneWidget);
        expect(find.text('1. Spice level'), findsOneWidget);
        expect(find.text(spec.allSelected), findsOneWidget);

        final remove = find.text(spec.remove);
        await tester.ensureVisible(remove);
        await tester.pumpAndSettle();
        await tester.tap(remove);
        await tester.pumpAndSettle();
        expect(find.text(spec.emptySummary), findsOneWidget);
        expect(find.text(spec.availableHeader), findsOneWidget);
        expect(find.text(spec.add), findsOneWidget);

        final add = find.text(spec.add);
        await tester.ensureVisible(add);
        await tester.pumpAndSettle();
        await tester.tap(add);
        await tester.pumpAndSettle();

        final review = find.text(spec.review);
        await tester.ensureVisible(review);
        await tester.pumpAndSettle();
        await tester.tap(review);
        await tester.pumpAndSettle();
        expect(find.text(spec.selectedSummary), findsOneWidget);
        expect(find.text('1. Spice level'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
}

class _CatalogConfigGateway extends _Gateway
    implements OwnerCatalogConfigurationReader {
  final configReads = <(CatalogConfigurationKind, String?, int?)>[];
  Future<CatalogConfigurationPage> Function(
    CatalogConfigurationKind kind,
    String? after,
    int? limit,
  )?
  configResponse;

  @override
  Future<CatalogConfigurationPage> readCatalogConfiguration(
    CatalogConfigurationKind kind, {
    String? after,
    int? limit,
  }) async {
    configReads.add((kind, after, limit));
    if (configResponse case final read?) return read(kind, after, limit);
    return const CatalogConfigurationPage([], null);
  }
}
