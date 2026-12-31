import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/auth/owner_business_catalog.dart';
import 'package:pos_backoffice/products/owner_bulk_availability.dart';
import 'package:pos_backoffice/products/owner_product_catalog.dart';
import 'package:pos_backoffice/products/owner_product_detail.dart';
import 'package:pos_backoffice/products/owner_products.dart';
import 'package:pos_design_system/pos_design_system.dart';

const _scope = (tenantId: 'tenant-a', storeId: 'store-a');

ProductRow _row(
  String id,
  int version, {
  bool archived = false,
  bool available = true,
}) => ProductRow(
  id: id,
  name: id,
  sku: id,
  category: 'food',
  effectivePrice: 20000,
  archived: archived,
  available: available,
  branchVersion: version,
);

class _Catalog
    implements
        OwnerProductReader,
        OwnerBulkAvailabilityWriter,
        OwnerStoreProfileReader,
        OwnerProductDetailReader {
  int reads = 0;
  bool fail = false, nameFail = false;
  @override
  Future<String> readSelectedStoreName(StoreRef store) async {
    expect(store, _scope);
    if (nameFail) throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    return 'Restored branch';
  }

  final commands = <BulkAvailabilityCommand>[];
  final details = <String>[];
  @override
  Future<ProductSettings> readProductDetail(String id) async {
    details.add(id);
    final product = rows.singleWhere((row) => row.id == id);
    return ProductSettings(
      id: product.id,
      name: product.name,
      sku: product.sku,
      categoryId: product.category,
      basePriceLak: product.effectivePrice,
      hasImage: false,
      modifierGroupIds: const [],
      archived: product.archived,
      version: 1,
      branch: BranchProductSettings(
        version: product.branchVersion,
        available: product.available,
        priceOverrideLak: null,
      ),
    );
  }

  @override
  Future<String> readProductCategoryName(String id) async => 'Food';
  @override
  Future<String> readModifierGroupName(String id) async => 'Options';
  final rows = <ProductRow>[
    _row('Food A', 0),
    _row('Food B', 4),
    _row('Archived', 8, archived: true),
  ];
  @override
  Future<ProductPage> readProducts(ProductQuery query) async {
    reads++;
    return ProductPage(List.of(rows), null);
  }

  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) async =>
      const ProductCategoryPage([], null);
  @override
  Future<void> saveAvailability(BulkAvailabilityCommand command) async {
    commands.add(command);
    if (fail) throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    for (var i = 0; i < rows.length; i++) {
      if (command.rows.containsKey(rows[i].id)) {
        rows[i] = _row(
          rows[i].id,
          rows[i].branchVersion + 1,
          available: command.available,
        );
      }
    }
  }
}

Widget _app(_Catalog catalog, {String? branchLabel = 'Branch A'}) =>
    MaterialApp(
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
          child: OwnerProducts(
            reader: catalog,
            scope: _scope,
            branchLabel: branchLabel,
          ),
        ),
      ),
    );

void main() {
  test(
    'uses immutable current branch context and verifies returned versions',
    () async {
      final command = BulkAvailabilityCommand(
        commandId: 'command-a',
        scope: _scope,
        rows: [_row('a', 0), _row('b', 4)],
        available: false,
      );
      final writer = OwnerBulkAvailability((path, body) async {
        expect(path, '/v1/products/bulk-update');
        expect(body, {
          'command_id': 'command-a',
          'expected_scope': {'tenant_id': 'tenant-a', 'store_id': 'store-a'},
          'rows': [
            {'id': 'a', 'expected_version': 0},
            {'id': 'b', 'expected_version': 4},
          ],
          'patch': {'available': false},
        });
        return [
          {'id': 'b', 'version': 5},
          {'id': 'a', 'version': 1},
        ];
      });
      await writer.saveAvailability(command);
      final malformed = OwnerBulkAvailability(
        (_, _) async => [
          {'id': 'a', 'version': 1},
          {'id': 'a', 'version': 1},
        ],
      );
      await expectLater(
        malformed.saveAvailability(command),
        throwsA(isA<OwnerAuthFailure>()),
      );
      expect(
        newCatalogCommandId(),
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
    },
  );

  testWidgets(
    'confirmed batch applies current versions, reloads, and excludes archived rows',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _Catalog();
      await tester.pumpWidget(_app(catalog));
      await tester.pumpAndSettle();
      // Desktop DataTable header selects only eligible visible rows.
      final boxes = find.byType(Checkbox);
      expect(boxes, findsWidgets);
      await tester.tap(boxes.first);
      await tester.pumpAndSettle();
      expect(find.text('2/50 selected'), findsOneWidget);
      await tester.tap(find.text('Set sold out'));
      await tester.pumpAndSettle();
      expect(find.textContaining('only for branch Branch A'), findsOneWidget);
      expect(catalog.commands, isEmpty);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(catalog.commands.single.scope, _scope);
      expect(catalog.commands.single.rows, {'Food A': 0, 'Food B': 4});
      expect(catalog.commands.single.available, isFalse);
      expect(catalog.reads, 2);
      expect(find.text('0/50 selected'), findsOneWidget);
      expect(
        find.text('Saved. Check the refreshed product list.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'cancellation sends no command; unconfirmed save reloads without automatic retry',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _Catalog()..fail = true;
      await tester.pumpWidget(_app(catalog));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set sold out'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(catalog.commands, isEmpty);
      await tester.tap(find.text('Set sold out'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(catalog.commands.length, 1);
      expect(catalog.reads, 2);
      expect(find.text('0/50 selected'), findsOneWidget);
      expect(
        find.text(
          'Update not confirmed. Check the refreshed list before trying again.',
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'restored bulk confirmation uses current profile or confirmed ID',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _Catalog();
      await tester.pumpWidget(_app(catalog, branchLabel: null));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set sold out'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('only for branch Restored branch'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      catalog.nameFail = true;
      await tester.tap(find.text('Set sold out'));
      await tester.pumpAndSettle();
      expect(find.textContaining('only for branch store-a'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(catalog.commands, isEmpty);
    },
  );
  testWidgets('mobile checkbox and product details are separate actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final catalog = _Catalog();
    await tester.pumpWidget(_app(catalog));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('1/50 selected'), findsOneWidget);
    expect(catalog.details, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Food A'));
    await tester.pumpAndSettle();
    expect(find.text('Product details'), findsOneWidget);
    expect(catalog.details, ['Food A']);
    await tester.tap(find.text('Back to products'));
    await tester.pumpAndSettle();
    expect(find.text('0/50 selected'), findsOneWidget);
    expect(catalog.commands, isEmpty);
  });
}
