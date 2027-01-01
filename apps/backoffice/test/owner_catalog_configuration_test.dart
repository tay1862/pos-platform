import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_app.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/catalog/owner_catalog_configuration.dart';
import 'package:pos_backoffice/catalog/owner_catalog_workspace.dart';
import 'package:pos_design_system/pos_design_system.dart';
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
  final businessReads = <String?>[];
  Future<OwnerBusinessPage> Function(String? after)? businessResponse;

  @override
  Future<OwnerBusinessPage> businesses({String? after}) async {
    businessReads.add(after);
    if (businessResponse case final load?) return load(after);
    return const OwnerBusinessPage([
      OwnerBusiness('tenant-fixture', 'Fixture business'),
    ], null);
  }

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
    'modifier group detail shares strict ordered signed-option decoding',
    () async {
      final calls = <String>[];
      final row = <String, Object?>{
        'id': 'group-a',
        'name': 'Current extras',
        'version': 3,
        'min_select': 0,
        'max_select': 2,
        'options': [
          {
            'id': 'option-a',
            'name': 'Free',
            'price_delta_lak': 0,
            'active': true,
          },
          {
            'id': 'option-b',
            'name': 'Retired',
            'price_delta_lak': -2000,
            'active': false,
          },
          {
            'id': 'option-c',
            'name': 'Extra',
            'price_delta_lak': 5000,
            'active': true,
          },
        ],
      };
      final adapter = OwnerCatalogConfiguration((path) async {
        calls.add(path);
        return row;
      });
      final result = await adapter.readModifierGroupDetails('group-a');
      expect(calls, ['/v1/modifier-groups/group-a']);
      expect(
        (
          result.id,
          result.name,
          result.version,
          result.minSelect,
          result.maxSelect,
        ),
        ('group-a', 'Current extras', 3, 0, 2),
      );
      expect(result.options.map((o) => (o.id, o.priceDeltaLak, o.active)), [
        ('option-a', 0, true),
        ('option-b', -2000, false),
        ('option-c', 5000, true),
      ]);
      for (final patch in <Map<String, Object?>>[
        {'id': 'different'},
        {'min_select': 3, 'max_select': 2},
        {'min_select': 3, 'max_select': 3},
        {
          'options': [
            {'id': 'same', 'name': 'A', 'price_delta_lak': 0, 'active': true},
            {'id': 'same', 'name': 'B', 'price_delta_lak': 0, 'active': true},
          ],
        },
        {
          'options': [
            {
              'id': 'a',
              'name': 'A',
              'price_delta_lak': 9007199254740992,
              'active': true,
            },
          ],
          'max_select': 1,
        },
      ]) {
        final bad = OwnerCatalogConfiguration((_) async => {...row, ...patch});
        await expectLater(
          bad.readModifierGroupDetails('group-a'),
          throwsA(isA<OwnerAuthFailure>()),
        );
      }
    },
  );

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
  testWidgets(
    'immediate category page and retry failures recover without losing the cursor',
    (tester) async {
      var failures = 2;
      final gateway = _Gateway()
        ..response = (kind, after) {
          if (after != null && failures-- > 0) {
            return Future<CatalogConfigurationPage>.error(
              const OwnerAuthFailure(OwnerAuthIssue.unavailable),
            );
          }
          return Future.value(
            after == null
                ? const CatalogConfigurationPage([_category], 'next-page')
                : const CatalogConfigurationPage([], null),
          );
        };
      await _open(tester, gateway);
      await tester.tap(find.text('ໝວດໝູ່').first);
      await tester.pumpAndSettle();
      expect(find.text('Fixture category'), findsOneWidget);

      await tester.tap(find.text('ໜ້າຕໍ່ໄປ'));
      // Flush the fast rejection before the rebuilt FutureBuilder subscribes.
      await tester.idle();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(find.text('ໂຫຼດບໍ່ສຳເລັດ'), findsOneWidget);
      expect(find.text('Fixture category'), findsNothing);
      expect(find.text('ບໍ່ພົບຂໍ້ມູນ'), findsNothing);
      await tester.tap(find.text('ລອງໃໝ່'));
      await tester.idle();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(find.text('ໂຫຼດບໍ່ສຳເລັດ'), findsOneWidget);
      await tester.tap(find.text('ລອງໃໝ່'));
      await tester.pumpAndSettle();
      expect(find.text('ບໍ່ພົບຂໍ້ມູນ'), findsOneWidget);
      expect(find.text('ໂຫຼດບໍ່ສຳເລັດ'), findsNothing);
      expect(gateway.reads, [
        (CatalogConfigurationKind.categories, null),
        (CatalogConfigurationKind.categories, 'next-page'),
        (CatalogConfigurationKind.categories, 'next-page'),
        (CatalogConfigurationKind.categories, 'next-page'),
      ]);
      await tester.tap(find.text('ໜ້າກ່ອນ'));
      await tester.pumpAndSettle();
      expect(find.text('Fixture category'), findsOneWidget);
      expect(gateway.reads.last, (CatalogConfigurationKind.categories, null));
    },
  );

  testWidgets('immediate modifier refresh failure retries at the same limit', (
    tester,
  ) async {
    var calls = 0;
    final gateway = _Gateway()
      ..response = (kind, after) => switch (++calls) {
        2 => Future<CatalogConfigurationPage>.error(
          const OwnerAuthFailure(OwnerAuthIssue.unavailable),
        ),
        _ => Future.value(const CatalogConfigurationPage([_group], null)),
      };
    await _open(tester, gateway);
    await tester.tap(find.text('ກຸ່ມຕົວເລືອກ').first);
    await tester.pumpAndSettle();
    expect(find.text('Fixture modifier group'), findsOneWidget);
    await tester.tap(find.text('ໂຫຼດໃໝ່'));
    await tester.idle();
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('ໂຫຼດບໍ່ສຳເລັດ'), findsOneWidget);
    expect(find.text('Fixture modifier group'), findsNothing);
    await tester.tap(find.text('ລອງໃໝ່'));
    await tester.pumpAndSettle();
    expect(find.text('Fixture modifier group'), findsOneWidget);
    expect(gateway.limits, [5, 5, 5]);
    expect(
      gateway.reads,
      List.filled(3, (CatalogConfigurationKind.modifiers, null)),
    );
  });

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
  testWidgets(
    'category and modifier drafts stay local across sections, with stale baseline and explicit discard',
    (tester) async {
      var currentCategory = _category;
      final gateway = _Gateway()
        ..response = (kind, after) async => switch (kind) {
          CatalogConfigurationKind.categories => CatalogConfigurationPage([
            currentCategory,
          ], null),
          CatalogConfigurationKind.modifiers => const CatalogConfigurationPage([
            _group,
          ], null),
        };
      await _open(tester, gateway);

      Future<void> tap(Finder control) async {
        await tester.ensureVisible(control);
        // ListView geometry is updated on the next layout after scrolling.
        await tester.pumpAndSettle();
        expect(control.hitTestable(), findsOneWidget);
        await tester.tap(control.hitTestable());
        await tester.pumpAndSettle();
      }

      final openCategory = find.byKey(
        const ValueKey(('open-category-draft', 'category-a')),
      );
      final openGroup = find.byKey(
        const ValueKey(('open-modifier-draft', 'group-a')),
      );
      final categoryName = find.byKey(const ValueKey('category-draft-name'));
      final groupName = find.byKey(const ValueKey('modifier-group-name'));
      final back = find.text('ກັບຫາລາຍການ');
      await tap(find.text('ໝວດໝູ່').first);
      await tap(openCategory);
      await tester.enterText(categoryName, 'Local category draft');
      await tester.pumpAndSettle();
      expect(find.text('ແບບຮ່າງເທົ່ານັ້ນ · ຍັງບໍ່ໄດ້ບັນທຶກ'), findsOneWidget);
      expect(find.text('ບັນທຶກ'), findsNothing);
      await tap(back);
      expect(find.text('Fixture category'), findsOneWidget);
      expect(find.text('Local category draft'), findsNothing);

      await tap(find.text('ກຸ່ມຕົວເລືອກ').first);
      await tap(openGroup);
      await tester.enterText(groupName, 'Local group draft');
      await tester.pumpAndSettle();
      await tap(find.byKey(const ValueKey('modifier-add-option')));
      final optionName = find.byKey(
        const ValueKey(('modifier-name', 'local-option-0')),
      );
      await tester.ensureVisible(optionName);
      await tester.pumpAndSettle();
      expect(optionName.hitTestable(), findsOneWidget);
      await tester.enterText(optionName, 'Local extra');
      await tester.pumpAndSettle();
      await tap(back);
      expect(find.text('Fixture modifier group'), findsOneWidget);
      expect(find.text('Local group draft'), findsNothing);

      currentCategory = const CategorySettings(
        'category-a',
        'Updated category baseline',
        4,
        sortOrder: 10,
        archived: false,
      );
      await tap(find.text('ໝວດໝູ່').first);
      await tap(openCategory);
      expect(find.text('Local category draft'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('configuration-draft-stale')),
        findsOneWidget,
      );
      await tap(find.byKey(const ValueKey('configuration-discard-draft')));
      await tap(find.text('ຍົກເລີກ'));
      expect(find.text('Local category draft'), findsOneWidget);
      await tap(find.byKey(const ValueKey('configuration-discard-draft')));
      await tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('ລຶບແບບຮ່າງ'),
        ),
      );
      await tap(openCategory);
      expect(find.text('Updated category baseline'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('configuration-draft-stale')),
        findsNothing,
      );
      expect(find.text('Local category draft'), findsNothing);
      await tap(back);
      await tap(find.text('ກຸ່ມຕົວເລືອກ').first);
      await tap(openGroup);
      expect(find.text('Local group draft'), findsOneWidget);
      expect(find.text('Local extra'), findsWidgets);
      expect(
        find.byKey(const ValueKey(('modifier-name', 'local-option-0'))),
        findsOneWidget,
      );
      // Changing section directly from the editor must retain the same draft.
      await tap(find.text('ສິນຄ້າ').first);
      expect(find.text('Fixture product'), findsOneWidget);
      await tap(find.text('ກຸ່ມຕົວເລືອກ').first);
      await tap(openGroup);
      expect(find.text('Local group draft'), findsOneWidget);
      expect(find.text('Local extra'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local configuration drafts reset when the workspace branch changes',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1250);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _Gateway();
      Widget app(StoreRef scope) => MaterialApp(
        locale: const Locale('en'),
        supportedLocales: PosLocale.supported,
        localizationsDelegates: PosLocale.delegates,
        theme: PosTheme.build(
          PosBrand.forest,
          Brightness.light,
          const Locale('en'),
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: OwnerCatalogWorkspace(
              scope: scope,
              reader: gateway,
              businessLabel: 'Fixture business',
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(_scope));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Categories').first);
      await tester.pumpAndSettle();
      final action = find.byKey(
        const ValueKey(('open-category-draft', 'category-a')),
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('category-draft-name')),
        'Old branch draft',
      );
      await tester.pumpAndSettle();
      expect(find.text('Old branch draft'), findsOneWidget);
      expect(find.text('Business: Fixture business'), findsOneWidget);
      expect(gateway.businessReads, isEmpty);

      await tester.pumpWidget(
        app((tenantId: _scope.tenantId, storeId: 'branch-other')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Old branch draft'), findsNothing);
      await tester.tap(find.text('Categories').first);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('Fixture category'), findsOneWidget);
      expect(find.text('Old branch draft'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('restored B04 reads exact business name without losing edits', (
    tester,
  ) async {
    final pending = Completer<OwnerBusinessPage>();
    final gateway = _Gateway()
      ..businessResponse = (after) async => after == null
          ? const OwnerBusinessPage([
              OwnerBusiness('other', 'Wrong business'),
            ], 'page-two')
          : pending.future;
    await _open(tester, gateway);
    expect(gateway.businessReads, isEmpty);
    await tester.tap(find.text('ໝວດໝູ່').first);
    await tester.pumpAndSettle();
    expect(gateway.businessReads, [null, 'page-two']);
    await tester.tap(
      find.byKey(const ValueKey(('open-category-draft', 'category-a'))),
    );
    await tester.pumpAndSettle();
    final label = find.byKey(const ValueKey('category-draft-business'));
    expect(tester.widget<Text>(label).data, contains('ID tenant-fixture'));
    await tester.enterText(
      find.byKey(const ValueKey('category-draft-name')),
      'Retained local name',
    );
    await tester.pumpAndSettle();
    pending.complete(
      const OwnerBusinessPage([
        OwnerBusiness('tenant-fixture', 'Resolved fixture business'),
      ], null),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(label).data,
      'ທຸລະກິດ: Resolved fixture business',
    );
    expect(find.text('Retained local name'), findsOneWidget);
    await tester.tap(find.text('ກຸ່ມຕົວເລືອກ').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey(('open-modifier-draft', 'group-a'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('ທຸລະກິດ: Resolved fixture business'), findsOneWidget);
    expect(gateway.businessReads, [null, 'page-two']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed business lookup retains explicit current ID fallback', (
    tester,
  ) async {
    final gateway = _Gateway()
      ..businessResponse = (_) async =>
          throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    await _open(tester, gateway);
    await tester.tap(find.text('ໝວດໝູ່').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey(('open-category-draft', 'category-a'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('ທຸລະກິດ: ບໍ່ພົບຊື່ · ID tenant-fixture'), findsOneWidget);
    expect(gateway.businessReads, [null]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('retry business name preserves an open local draft', (
    tester,
  ) async {
    final pending = Completer<OwnerBusinessPage>();
    final gateway = _Gateway();
    gateway.businessResponse = (_) async {
      if (gateway.businessReads.length == 1) {
        throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
      }
      return pending.future;
    };
    await _open(tester, gateway);
    await tester.tap(find.text('ໝວດໝູ່').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey(('open-category-draft', 'category-a'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('ທຸລະກິດ: ບໍ່ພົບຊື່ · ID tenant-fixture'), findsOneWidget);
    final input = find.byKey(const ValueKey('category-draft-name'));
    await tester.enterText(input, 'Retry keeps this draft');
    await tester.pumpAndSettle();
    final retry = find.byKey(const ValueKey('retry-catalog-business-name'));
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(gateway.businessReads, [null, null]);
    expect(retry, findsNothing);
    expect(find.text('Retry keeps this draft'), findsOneWidget);
    expect(
      find.text('ທຸລະກິດ: ກຳລັງໂຫຼດຊື່ · ID tenant-fixture'),
      findsOneWidget,
    );
    pending.complete(
      const OwnerBusinessPage([
        OwnerBusiness('tenant-fixture', 'Recovered business'),
      ], null),
    );
    await tester.pumpAndSettle();
    expect(find.text('ທຸລະກິດ: Recovered business'), findsOneWidget);
    expect(find.text('Retry keeps this draft'), findsOneWidget);
    expect(retry, findsNothing);
    expect(gateway.businessReads, [null, null]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cyclic business cursor stops without displaying another business',
    (tester) async {
      final gateway = _Gateway()
        ..businessResponse = (_) async => const OwnerBusinessPage([
          OwnerBusiness('other', 'Wrong business'),
        ], 'same-page');
      await _open(tester, gateway);
      await tester.tap(find.text('ໝວດໝູ່').first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey(('open-category-draft', 'category-a'))),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('ທຸລະກິດ: ບໍ່ພົບຊື່ · ID tenant-fixture'),
        findsOneWidget,
      );
      expect(find.textContaining('Wrong business'), findsNothing);
      expect(gateway.businessReads, [null, 'same-page']);
    },
  );

  testWidgets('late name response cannot label a changed workspace', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1250);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = Completer<OwnerBusinessPage>();
    final gateway = _Gateway();
    gateway.businessResponse = (_) => gateway.businessReads.length == 1
        ? pending.future
        : Future.value(
            const OwnerBusinessPage([
              OwnerBusiness('new-tenant', 'New business'),
            ], null),
          );
    Widget app(StoreRef scope) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: PosLocale.supported,
      localizationsDelegates: PosLocale.delegates,
      theme: PosTheme.build(
        PosBrand.forest,
        Brightness.light,
        const Locale('en'),
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: OwnerCatalogWorkspace(scope: scope, reader: gateway),
        ),
      ),
    );
    await tester.pumpWidget(app(_scope));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categories').first);
    await tester.pumpAndSettle();
    expect(gateway.businessReads, [null]);
    await tester.pumpWidget(
      app((tenantId: 'new-tenant', storeId: 'new-store')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categories').first);
    await tester.pumpAndSettle();
    final action = find.byKey(
      const ValueKey(('open-category-draft', 'category-a')),
    );
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('Business: New business'), findsOneWidget);
    pending.complete(
      const OwnerBusinessPage([
        OwnerBusiness('tenant-fixture', 'Old business'),
      ], 'unused-cursor'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Business: New business'), findsOneWidget);
    expect(find.textContaining('Old business'), findsNothing);
    expect(gateway.businessReads, [null, null]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'saved product filters survive local section switches but reset on branch change',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1250);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _Gateway();
      Widget app(StoreRef scope) => MaterialApp(
        locale: const Locale('en'),
        supportedLocales: PosLocale.supported,
        localizationsDelegates: PosLocale.delegates,
        theme: PosTheme.build(
          PosBrand.forest,
          Brightness.light,
          const Locale('en'),
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: OwnerCatalogWorkspace(
              scope: scope,
              reader: gateway,
              businessLabel: 'Fixture business',
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(_scope));
      await tester.pumpAndSettle();
      Future<void> tap(Finder control) async {
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Saved filters'));
      await tap(find.text('Save applied filters'));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'My workspace',
      );
      await tap(find.text('Save filter'));
      expect(find.text('Apply: My workspace'), findsOneWidget);
      await tap(find.text('Categories').first);
      await tap(find.text('Products').first);
      expect(find.text('Apply: My workspace'), findsOneWidget);
      await tester.pumpWidget(
        app((tenantId: _scope.tenantId, storeId: 'new-branch')),
      );
      await tester.pumpAndSettle();
      await tap(find.text('Saved filters'));
      expect(find.text('Apply: My workspace'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('catalog shortcut cannot focus the hidden Products section', (
    tester,
  ) async {
    final gateway = _Gateway();
    await _open(tester, gateway);
    final search = find.byType(TextField).first;
    final node = tester.widget<TextField>(search).focusNode!;
    await tester.enterText(search, 'Unsubmitted fixture');
    await tester.pumpAndSettle();
    await tester.tap(find.text('ໝວດໝູ່').first);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(node.hasFocus, isFalse);
    expect(find.text('Fixture category'), findsOneWidget);
    await tester.tap(find.text('ສິນຄ້າ').first);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(search).controller!.text,
      'Unsubmitted fixture',
    );
    expect(tester.takeException(), isNull);
  });
}
