import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/auth/owner_business_catalog.dart';
import 'package:pos_backoffice/products/owner_bulk_availability.dart';
import 'package:pos_backoffice/products/owner_product_catalog.dart';
import 'package:pos_backoffice/products/owner_product_detail.dart';
import 'package:pos_backoffice/products/owner_products.dart';
import 'package:pos_backoffice/products/owner_product_saved_views.dart';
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

class _PriceCatalog extends _Catalog implements OwnerBulkBranchPriceWriter {
  final priceCommands = <BulkBranchPriceCommand>[];
  @override
  Future<void> saveBranchPrice(BulkBranchPriceCommand command) async {
    priceCommands.add(command);
    for (var i = 0; i < rows.length; i++) {
      if (command.rows.containsKey(rows[i].id)) {
        final row = rows[i];
        rows[i] = ProductRow(
          id: row.id,
          name: row.name,
          sku: row.sku,
          category: row.category,
          effectivePrice: command.priceLak ?? 20000,
          archived: row.archived,
          available: row.available,
          branchVersion: row.branchVersion + 1,
        );
      }
    }
  }
}

class _IntegratedCatalog extends _PriceCatalog {
  @override
  Future<ProductSettings> readProductDetail(String id) async {
    details.add(id);
    final row = rows.singleWhere((row) => row.id == id);
    return ProductSettings(
      id: id,
      name: row.name,
      sku: row.sku,
      categoryId: row.category,
      basePriceLak: 20000,
      hasImage: false,
      modifierGroupIds: const [],
      archived: row.archived,
      version: 1,
      branch: BranchProductSettings(
        version: row.branchVersion,
        available: row.available,
        priceOverrideLak: row.effectivePrice == 20000
            ? null
            : row.effectivePrice,
      ),
    );
  }

  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) async =>
      const ProductCategoryPage([
        ProductCategory('food', 'Food', archived: false),
      ], null);
}

class _SavedViewCatalog extends _Catalog {
  final queries = <ProductQuery>[];

  @override
  Future<ProductPage> readProducts(ProductQuery query) async {
    queries.add(query);
    return ProductPage(List.of(rows), query.after == null ? 'next' : null);
  }

  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) async =>
      const ProductCategoryPage([ProductCategory('food', 'Food')], null);
}

Widget _app(
  _Catalog catalog, {
  String? branchLabel = 'Branch A',
  Locale locale = const Locale('en'),
  EdgeInsetsGeometry? padding,
}) => MaterialApp(
  locale: locale,
  supportedLocales: PosLocale.supported,
  localizationsDelegates: PosLocale.delegates,
  theme: PosTheme.build(PosBrand.forest, Brightness.light, locale),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: padding,
      child: OwnerProducts(
        reader: catalog,
        scope: _scope,
        branchLabel: branchLabel,
      ),
    ),
  ),
);

void main() {
  test('saved filter names are bounded, unique and single line', () {
    expect(ProductSavedView.validName('  Food  ', const []), isTrue);
    expect(ProductSavedView.nameKey('  FOOD  '), 'food');
    for (final name in ['', '   ', 'Food', 'one\ntwo', 'x' * 41]) {
      expect(ProductSavedView.validName(name, const ['food']), isFalse);
    }
    expect(ProductSavedView.maximum, 10);
  });

  testWidgets(
    'saved applied filters restore controls, first page and clear selection without writes',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _SavedViewCatalog();
      await tester.pumpWidget(_app(catalog));
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> choose(String label, String value) async {
        await tap(find.byKey(ValueKey((label, 0))));
        await tap(find.text(value).last);
      }

      final search = find.byType(TextField).first;
      await tester.enterText(search, 'Food');
      await tap(find.text('Search'));
      await choose('Category', 'Food');
      await choose('Archive status', 'Active');
      await choose('Branch availability', 'Sold out');
      await choose('Sort', 'Branch price');
      await choose('Direction', 'Descending');
      await choose('Rows per page', '50');
      await tap(find.text('Next page'));
      expect(catalog.queries.last.after, 'next');
      await tester.enterText(search, 'Unsubmitted input');
      await tap(find.text('Saved filters'));
      expect(
        find.text('Current workspace only · not retained after reload'),
        findsOneWidget,
      );
      await tap(find.text('Save applied filters'));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Food view',
      );
      await tap(find.text('Save filter'));
      final saved = find.byKey(
        const ValueKey(('apply-saved-view', 'food view')),
      );
      expect(saved, findsOneWidget);
      await tap(find.text('Reset filters'));
      expect(catalog.queries.last.search, '');
      await tap(find.text('Next page'));
      // Desktop DataTable header selects the two eligible non-archived rows.
      await tap(find.byType(Checkbox).first);
      expect(find.text('2/50 selected'), findsOneWidget);
      final before = catalog.queries.length;
      await tap(saved);
      expect(catalog.queries.length, before + 1);
      final restored = catalog.queries.last;
      expect(
        (
          restored.search,
          restored.category,
          restored.archived,
          restored.available,
          restored.sort,
          restored.ascending,
          restored.limit,
          restored.after,
        ),
        ('Food', 'food', false, false, ProductSort.price, false, 50, null),
      );
      expect(tester.widget<TextField>(search).controller!.text, 'Food');
      expect(find.text('Page 1'), findsOneWidget);
      expect(find.text('0/50 selected'), findsOneWidget);
      expect(
        tester
            .state<FormFieldState<String>>(
              find.byKey(const ValueKey(('Category', 2))),
            )
            .value,
        'food',
      );
      expect(
        tester
            .state<FormFieldState<int>>(
              find.byKey(const ValueKey(('Rows per page', 2))),
            )
            .value,
        50,
      );
      await tap(find.text('Save applied filters'));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'FOOD VIEW',
      );
      await tester.pumpAndSettle();
      expect(find.text('Check the filter name'), findsOneWidget);
      await tap(find.text('Cancel'));
      await tap(find.byKey(const ValueKey(('remove-saved-view', 'food view'))));
      expect(saved, findsNothing);
      expect(catalog.commands, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'catalog Ctrl and Cmd K focus search without submitting or clearing rows',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1250);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _SavedViewCatalog();
      await tester.pumpWidget(_app(catalog));
      await tester.pumpAndSettle();
      final search = find.byType(TextField).first;
      final node = tester.widget<TextField>(search).focusNode!;
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(find.text('2/50 selected'), findsOneWidget);
      await tester.enterText(search, 'Unsubmitted search');
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expect(find.text('List shortcut: Ctrl/⌘+K'), findsOneWidget);
      final reads = catalog.queries.length;
      for (final modifier in [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(node.hasFocus, isFalse);
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();
        expect(node.hasFocus, isTrue);
        expect(
          tester.widget<TextField>(search).controller!.text,
          'Unsubmitted search',
        );
        expect(catalog.queries.length, reads);
        expect(find.text('2/50 selected'), findsOneWidget);
      }
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(catalog.queries.length, reads + 1);
      expect(catalog.queries.last.search, 'Unsubmitted search');
      expect(find.text('0/50 selected'), findsOneWidget);
      expect(catalog.commands, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search shortcut cannot focus hidden list while bulk confirmation or product detail is open',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1250);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _SavedViewCatalog();
      await tester.pumpWidget(_app(catalog));
      await tester.pumpAndSettle();
      final node = tester
          .widget<TextField>(find.byType(TextField).first)
          .focusNode!;
      Future<void> shortcut() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set sold out'));
      await tester.pumpAndSettle();
      await shortcut();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(node.hasFocus, isFalse);
      expect(catalog.commands, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Food A'));
      await tester.pumpAndSettle();
      await shortcut();
      expect(find.text('Product details'), findsOneWidget);
      expect(node.hasFocus, isFalse);
      expect(catalog.queries.length, 1);
      expect(tester.takeException(), isNull);
    },
  );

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
  test('branch price serializes explicit zero and reset without availability or shared edits', () async {
    final rows = [_row('a', 0)];
    final calls = <Object?>[];
    final writer = OwnerBulkAvailability((path, body) async {
      expect(path, '/v1/products/bulk-update');
      expect(body['expected_scope'], {
        'tenant_id': 'tenant-a',
        'store_id': 'store-a',
      });
      calls.add(body['patch']);
      return [
        {'id': 'a', 'version': 1},
      ];
    });
    await writer.saveBranchPrice(
      BulkBranchPriceCommand(
        commandId: 'one',
        scope: _scope,
        rows: rows,
        priceLak: 0,
      ),
    );
    await writer.saveBranchPrice(
      BulkBranchPriceCommand(
        commandId: 'two',
        scope: _scope,
        rows: rows,
        priceLak: null,
      ),
    );
    expect(calls, [
      {
        'branch_price': {'kind': 'override', 'price_lak': 0},
      },
      {
        'branch_price': {'kind': 'base'},
      },
    ]);
    await expectLater(
      writer.saveBranchPrice(
        BulkBranchPriceCommand(
          commandId: 'three',
          scope: _scope,
          rows: rows,
          priceLak: -1,
        ),
      ),
      throwsA(isA<OwnerAuthFailure>()),
    );
    expect(calls.length, 2);
    expect(parseBranchPriceLak('0'), 0);
    expect(parseBranchPriceLak(' 12000 '), 12000);
    for (final bad in ['', '-1', '1.5', '1,000', '9007199254740992', '1e3']) {
      expect(parseBranchPriceLak(bad), isNull);
    }
  });

  testWidgets(
    'branch price confirmation accepts only whole kip and reset preserves availability',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _PriceCatalog();
      await tester.pumpWidget(_app(catalog));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set branch price'));
      await tester.pumpAndSettle();
      expect(find.textContaining('only for branch Branch A'), findsOneWidget);
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '1.5');
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid whole kip amount'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNull,
      );
      await tester.enterText(field, '0');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(catalog.priceCommands.single.priceLak, 0);
      expect(catalog.priceCommands.single.rows, {'Food A': 0, 'Food B': 4});
      expect(catalog.rows.first.effectivePrice, 0);
      expect(catalog.rows.first.available, true);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use base price'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(catalog.priceCommands.last.priceLak, isNull);
      expect(catalog.priceCommands.last.rows, {'Food A': 1, 'Food B': 5});
      expect(catalog.rows.first.effectivePrice, 20000);
      expect(catalog.rows.first.available, true);
      expect(catalog.commands, isEmpty);
    },
  );
  testWidgets(
    'local product draft survives confirmed branch availability and price without writing shared fields',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1250);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _IntegratedCatalog();
      await tester.pumpWidget(_app(catalog));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Food A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open edit draft'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Local curry');
      await tester.enterText(fields.at(3), '12345');
      await tester.tap(find.text('Review draft'));
      await tester.pumpAndSettle();
      expect(find.text('Local curry'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
      expect(catalog.commands, isEmpty);
      expect(catalog.priceCommands, isEmpty);

      await tester.tap(find.text('Back to details'));
      await tester.pumpAndSettle();
      expect(find.text('Local curry'), findsNothing);
      await tester.tap(find.text('Back to products'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set sold out'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set branch price'));
      await tester.pumpAndSettle();
      final priceField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(priceField, '25000');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(catalog.commands.single.rows, {'Food A': 0, 'Food B': 4});
      expect(catalog.priceCommands.single.rows, {'Food A': 1, 'Food B': 5});
      expect(catalog.rows.first.name, 'Food A');
      expect(catalog.rows.first.effectivePrice, 25000);
      expect(catalog.rows.first.available, isFalse);
      expect(catalog.rows.first.branchVersion, 2);

      await tester.tap(find.widgetWithText(TextButton, 'Food A'));
      await tester.pumpAndSettle();
      expect(find.text('Local curry'), findsNothing);
      expect(find.text('Product details'), findsOneWidget);
      await tester.tap(find.text('Open edit draft'));
      await tester.pumpAndSettle();
      expect(find.text('Local curry'), findsOneWidget);
      expect(find.text('12345'), findsOneWidget);
      expect(catalog.commands, hasLength(1));
      expect(catalog.priceCommands, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'branch price dialog stays usable on narrow view with large text and keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final catalog = _PriceCatalog();
      await tester.pumpWidget(_app(catalog));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(Checkbox).first);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Set branch price'));
      await tester.tap(find.text('Set branch price'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final input = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(input);
      await tester.enterText(input, '12000');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Cancel with a live valid amount still must not send a command.
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(catalog.priceCommands, isEmpty);
    },
  );

  testWidgets('long Lao bulk rows wrap and keep checkbox actions separate', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final loader = FontLoader('packages/pos_design_system/NotoSansLao')
        ..addFont(
          rootBundle.load(
            'packages/pos_design_system/assets/fonts/NotoSansLao.ttf',
          ),
        );
      await loader.load();
    });
    tester.view.physicalSize = const Size(320, 844);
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
    final catalog = _Catalog()
      ..rows.clear()
      ..rows.addAll([
        for (final (id, name) in [('spicy', spicy), ('mild', mild)])
          ProductRow(
            id: id,
            name: name,
            sku: 'noodle-$id',
            category: 'food',
            effectivePrice: 20000,
            archived: false,
            available: true,
            branchVersion: 0,
          ),
      ]);
    final original = List.of(catalog.rows);
    await tester.pumpWidget(
      _app(
        catalog,
        locale: const Locale('lo'),
        padding: const EdgeInsets.all(PosSpace.xl),
      ),
    );
    await tester.pumpAndSettle();

    for (final name in [spicy, mild]) {
      final action = find.widgetWithText(TextButton, name);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(find.text(name));
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
        paragraph.size.height,
        greaterThanOrEqualTo(
          paragraph.getMinIntrinsicHeight(paragraph.size.width),
        ),
      );
    }

    Finder checkbox(String name) => find.byWidgetPredicate(
      (widget) => widget is Checkbox && widget.semanticLabel == name,
    );
    final spicyBox = checkbox(spicy);
    final mildBox = checkbox(mild);
    expect(find.byType(Checkbox), findsNWidgets(2));
    await tester.ensureVisible(mildBox);
    await tester.pumpAndSettle();
    await tester.tap(mildBox);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(mildBox).value, isTrue);
    expect(tester.widget<Checkbox>(spicyBox).value, isFalse);
    expect(find.text('ເລືອກ 1/50'), findsOneWidget);
    expect(catalog.details, isEmpty);

    final spicyAction = find.widgetWithText(TextButton, spicy);
    await tester.ensureVisible(spicyAction);
    await tester.pumpAndSettle();
    await tester.tap(spicyAction);
    await tester.pumpAndSettle();
    expect(catalog.details, ['spicy']);
    expect(find.text('ລາຍລະອຽດສິນຄ້າ'), findsOneWidget);

    final back = find.text('ກັບຫາລາຍການ');
    await tester.ensureVisible(back);
    await tester.pumpAndSettle();
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('ເລືອກ 0/50'), findsOneWidget);
    expect(tester.widget<Checkbox>(mildBox).value, isFalse);
    expect(tester.widget<Checkbox>(spicyBox).value, isFalse);
    expect(find.text('noodle-spicy'), findsOneWidget);
    expect(find.text('noodle-mild'), findsOneWidget);
    expect(catalog.reads, 1);
    expect(catalog.rows, original);
    expect(catalog.commands, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
