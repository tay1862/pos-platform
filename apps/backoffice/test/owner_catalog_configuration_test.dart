import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_app.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/catalog/owner_catalog_configuration.dart';
import 'package:pos_backoffice/products/owner_product_catalog.dart';

const _scope = (tenantId: 'tenant-fixture', storeId: 'branch-fixture');

const _category = CategorySettings(
  'category-a',
  'Fixture category',
  3,
  sortOrder: 9,
  archived: true,
);

const _group = ModifierGroupSettings(
  'group-a',
  'Fixture modifier group',
  2,
  minSelect: 1,
  maxSelect: 2,
  options: [
    ModifierOptionSettings('option-a', 'Fixture extra', 5000, true),
    ModifierOptionSettings('option-b', 'Fixture removed', -2000, false),
  ],
);

class _Gateway extends Fake
    implements
        OwnerGateway,
        OwnerProductReader,
        OwnerCatalogConfigurationReader {
  final reads = <(CatalogConfigurationKind, String?)>[];
  final limits = <int?>[];
  Future<CatalogConfigurationPage> Function(
    CatalogConfigurationKind kind,
    String? after,
  )?
  response;

  @override
  bool get signOutPending => false;

  @override
  Future<OwnerIdentity> identity() async =>
      const OwnerIdentity('fixture-owner', _scope);

  @override
  Future<ProductPage> readProducts(ProductQuery query) async =>
      const ProductPage([
        ProductRow(
          id: 'product-a',
          name: 'Fixture product',
          sku: 'fixture-product',
          category: 'category-a',
          effectivePrice: 23000,
          branchVersion: 0,
          archived: false,
          available: true,
        ),
      ], null);

  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) async =>
      const ProductCategoryPage([
        ProductCategory('category-a', 'Fixture category'),
      ], null);

  @override
  Future<CatalogConfigurationPage> readCatalogConfiguration(
    CatalogConfigurationKind kind, {
    String? after,
    int? limit,
  }) async {
    reads.add((kind, after));
    limits.add(limit);
    if (response case final load?) return load(kind, after);
    return switch (kind) {
      CatalogConfigurationKind.categories =>
        after == null
            ? const CatalogConfigurationPage([_category], 'next-page')
            : const CatalogConfigurationPage([], null),
      CatalogConfigurationKind.modifiers => const CatalogConfigurationPage([
        _group,
      ], null),
    };
  }
}

Future<void> _open(WidgetTester tester, _Gateway gateway) async {
  tester.view.physicalSize = const Size(1280, 1250);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(OwnerApp(gateway: gateway));
  await tester.pumpAndSettle();
}

void main() {
  test(
    'typed category and signed modifier option reads use bounded cursor URLs',
    () async {
      final paths = <String>[];
      final adapter = OwnerCatalogConfiguration((path) async {
        paths.add(path);
        if (path.startsWith('/v1/categories')) {
          return {
            'items': [
              {
                'id': 'category-a',
                'name': 'Fixture category',
                'version': 3,
                'sort_order': 9,
                'archived': true,
              },
            ],
            'next': 'page-two',
          };
        }
        return {
          'items': [
            {
              'id': 'group-a',
              'name': 'Fixture modifier group',
              'version': 2,
              'min_select': 1,
              'max_select': 2,
              'options': [
                {
                  'id': 'option-a',
                  'name': 'Fixture extra',
                  'price_delta_lak': 5000,
                  'active': true,
                },
                {
                  'id': 'option-b',
                  'name': 'Fixture removed',
                  'price_delta_lak': -2000,
                  'active': false,
                },
              ],
            },
          ],
          'next': null,
        };
      });
      final categories = await adapter.readCatalogConfiguration(
        CatalogConfigurationKind.categories,
      );
      final row = categories.items.single as CategorySettings;
      expect(row.sortOrder, 9);
      expect(row.archived, true);
      expect(row.version, 3);
      expect(categories.next, 'page-two');
      final modifiers = await adapter.readCatalogConfiguration(
        CatalogConfigurationKind.modifiers,
        after: 'group-cursor',
      );
      final group = modifiers.items.single as ModifierGroupSettings;
      expect(group.minSelect, 1);
      expect(group.maxSelect, 2);
      expect(group.options.last.priceDeltaLak, -2000);
      expect(group.options.last.active, false);
      expect(paths, [
        '/v1/categories?limit=25',
        '/v1/modifier-groups?limit=5&after=group-cursor',
      ]);
    },
  );

  test(
    'invalid paging and malformed configuration fail without placeholder data',
    () async {
      for (final result in <Map<String, Object?>>[
        {'items': [], 'next': 'bad'},
        {'items': [], 'next': 4},
        {'items': []},
        {
          'items': [
            {
              'id': 'a',
              'name': 'A',
              'sort_order': 1,
              'archived': false,
              'version': 0,
            },
          ],
          'next': null,
        },
        {
          'items': [
            {
              'id': 'a',
              'name': 'A',
              'sort_order': 1.2,
              'archived': false,
              'version': 1,
            },
          ],
          'next': null,
        },
      ]) {
        final adapter = OwnerCatalogConfiguration((_) async => result);
        await expectLater(
          adapter.readCatalogConfiguration(CatalogConfigurationKind.categories),
          throwsA(isA<OwnerAuthFailure>()),
        );
      }
      final sameCursor = OwnerCatalogConfiguration(
        (_) async => {
          'items': [
            {
              'id': 'a',
              'name': 'A',
              'sort_order': 1,
              'archived': false,
              'version': 1,
            },
          ],
          'next': 'again',
        },
      );
      await expectLater(
        sameCursor.readCatalogConfiguration(
          CatalogConfigurationKind.categories,
          after: 'again',
        ),
        throwsA(isA<OwnerAuthFailure>()),
      );
    },
  );

  testWidgets(
    'catalog navigation reads categories, paginates, and shows modifier option status and signed price',
    (tester) async {
      final gateway = _Gateway();
      await _open(tester, gateway);
      expect(find.text('Fixture product'), findsOneWidget);
      expect(gateway.reads, isEmpty);

      await tester.tap(find.text('ໝວດໝູ່').first);
      await tester.pumpAndSettle();
      expect(gateway.reads, [(CatalogConfigurationKind.categories, null)]);
      expect(find.text('Fixture product'), findsNothing);
      expect(find.text('Fixture category'), findsOneWidget);
      expect(find.text('ລຳດັບ: 9'), findsOneWidget);
      expect(find.text('ເກັບໄວ້'), findsOneWidget);
      await tester.tap(find.text('ໜ້າຕໍ່ໄປ'));
      await tester.pumpAndSettle();
      expect(gateway.reads.last, (
        CatalogConfigurationKind.categories,
        'next-page',
      ));
      expect(find.text('ບໍ່ພົບຂໍ້ມູນ'), findsOneWidget);
      await tester.tap(find.text('ໜ້າກ່ອນ'));
      await tester.pumpAndSettle();
      expect(find.text('Fixture category'), findsOneWidget);

      await tester.tap(find.text('ກຸ່ມຕົວເລືອກ').first);
      await tester.pumpAndSettle();
      expect(gateway.reads.last, (CatalogConfigurationKind.modifiers, null));
      expect(find.text('Fixture modifier group'), findsOneWidget);
      expect(find.text('ເລືອກ 1–2'), findsOneWidget);
      expect(find.text('Fixture extra'), findsNothing);
      await tester.tap(find.text('ເບິ່ງຕົວເລືອກເພີ່ມ'));
      await tester.pumpAndSettle();
      expect(find.text('Fixture extra'), findsOneWidget);
      expect(find.text('5.000 ₭'), findsOneWidget);
      expect(find.text('-2.000 ₭'), findsOneWidget);
      expect(find.text('ບໍ່ໃຊ້ງານ'), findsOneWidget);
      expect(find.text('ບັນທຶກ'), findsNothing);
      await tester.tap(find.text('ສິນຄ້າ').first);
      await tester.pumpAndSettle();
      expect(find.text('Fixture product'), findsOneWidget);
      expect(find.text('Fixture modifier group'), findsNothing);
    },
  );

  testWidgets(
    'switching page while category read is pending ignores late response',
    (tester) async {
      final pending = Completer<CatalogConfigurationPage>();
      final gateway = _Gateway()
        ..response = (kind, after) =>
            kind == CatalogConfigurationKind.categories
            ? pending.future
            : Future.value(const CatalogConfigurationPage([_group], null));
      await _open(tester, gateway);
      await tester.tap(find.text('ໝວດໝູ່').first);
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(find.text('ກຸ່ມຕົວເລືອກ').first);
      await tester.pumpAndSettle();
      pending.complete(const CatalogConfigurationPage([_category], null));
      await tester.pumpAndSettle();
      expect(find.text('Fixture modifier group'), findsOneWidget);
      expect(find.text('Fixture category'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('unavailable modifier page can restart with one group', (
    tester,
  ) async {
    final gateway = _Gateway();
    gateway.response = (kind, after) async {
      if (gateway.limits.last != 1) {
        throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
      }
      return const CatalogConfigurationPage([_group], null);
    };
    await _open(tester, gateway);
    await tester.tap(find.text('ກຸ່ມຕົວເລືອກ').first);
    await tester.pumpAndSettle();
    expect(gateway.limits, [5]);
    await tester.tap(find.text('ເລີ່ມໃໝ່ · 1 ກຸ່ມຕໍ່ໜ້າ'));
    await tester.pumpAndSettle();
    expect(gateway.limits, [5, 1]);
    expect(find.text('Fixture modifier group'), findsOneWidget);
  });
}
