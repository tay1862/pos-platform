import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/products/owner_product_catalog.dart';
import 'package:pos_backoffice/products/owner_product_page_routes.dart';
import 'package:pos_backoffice/products/owner_product_route.dart';
import 'package:pos_localization/pos_localization.dart';

ProductRow _product(String id, String category) => ProductRow(
  id: id,
  name: 'Product $id',
  sku: id,
  category: category,
  effectivePrice: 10000,
  branchVersion: 1,
  archived: false,
  available: true,
);
Map<String, Object?> _route(
  String target,
  String? station, {
  bool? inherit,
  bool required = true,
}) => {
  'target_id': target,
  'station_id': station,
  'production_required': required,
  'version': 1,
  'inherit_category': ?inherit,
};
Map<String, Object?> _data() => {
  'stations': [
    {'id': 'kitchen', 'name': 'Kitchen', 'active': true},
    {'id': 'bar', 'name': 'Bar', 'active': false},
  ],
  'category_routes': [_route('menu', 'kitchen')],
  'product_routes': [
    _route('none', null, inherit: false, required: false),
    _route('bar', 'bar', inherit: false),
    _route('inherit', null, inherit: true, required: false),
  ],
};
final _first = ProductPage([
  _product('inherit', 'menu'),
  _product('bar', 'menu'),
  _product('none', 'menu'),
  _product('missing', 'other'),
], null);

class _Reader implements OwnerProductPageRouteReader {
  final requests = <List<RoutePageTarget>>[];
  Future<Map<String, ProductRoutePreview>> Function(List<RoutePageTarget>)?
  response;
  @override
  Future<Map<String, ProductRoutePreview>> readProductPageRoutes(
    List<RoutePageTarget> targets,
  ) async {
    requests.add(List.of(targets));
    return response?.call(targets) ??
        OwnerProductRoute((_) async => _data()).readProductPageRoutes(targets);
  }
}

Widget _app(_Reader reader, ProductPage page) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: PosLocale.supported,
  localizationsDelegates: PosLocale.delegates,
  home: Scaffold(
    body: ListView(
      children: [OwnerProductPageRoutes(page: page, reader: reader)],
    ),
  ),
);
Future<void> _tap(WidgetTester t, String label, {bool settle = true}) async {
  await t.pumpAndSettle();
  final target = find.text(label);
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  expect(
    (Offset.zero & (t.view.physicalSize / t.view.devicePixelRatio)).contains(
      t.getCenter(target),
    ),
    isTrue,
  );
  await t.tap(target);
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
  }
}

void main() {
  test(
    'one GET matches B03 precedence and state for each loaded product',
    () async {
      var reads = 0;
      final adapter = OwnerProductRoute((path) async {
        expect(path, '/v1/station-routes');
        reads++;
        return _data();
      });
      final targets = [
        for (final p in _first.items) (productId: p.id, categoryId: p.category),
      ];
      final actual = await adapter.readProductPageRoutes(targets);
      expect(reads, 1);
      expect(actual.values.map((r) => r.state), [
        ProductRouteState.station,
        ProductRouteState.inactiveStation,
        ProductRouteState.noProduction,
        ProductRouteState.unconfigured,
      ]);
      for (final target in targets) {
        final expected = await adapter.readProductRoute(
          target.productId,
          target.categoryId,
        );
        final a = actual[target.productId]!;
        expect(
          (a.source, a.state, a.stationName, a.stationId, a.version),
          (
            expected.source,
            expected.state,
            expected.stationName,
            expected.stationId,
            expected.version,
          ),
        );
      }
      expect(reads, 5);
      expect(await adapter.readProductPageRoutes([]), isEmpty);
      expect(reads, 5);
      await expectLater(
        adapter.readProductPageRoutes([targets.first, targets.first]),
        throwsA(isA<OwnerAuthFailure>()),
      );
      await expectLater(
        adapter.readProductPageRoutes(
          List.generate(101, (i) => (productId: '$i', categoryId: 'menu')),
        ),
        throwsA(isA<OwnerAuthFailure>()),
      );
      expect(reads, 5);
    },
  );
  testWidgets(
    'page summary lists names, attention filter is local and no production is not flagged',
    (t) async {
      final r = _Reader();
      await t.pumpWidget(_app(r, _first));
      await t.pumpAndSettle();
      expect(r.requests, isEmpty);
      await _tap(t, 'Check routes on this page');
      expect(r.requests.single.length, 4);
      expect(find.text('4 products · 2 need attention'), findsOneWidget);
      expect(find.text('Product inherit'), findsOneWidget);
      expect(find.text('Kitchen'), findsOneWidget);
      expect(find.text('Product none'), findsOneWidget);
      expect(find.text('No production'), findsOneWidget);
      expect(find.text('Inactive station · Bar'), findsOneWidget);
      expect(find.text('Unconfigured destination'), findsOneWidget);
      await _tap(t, 'Needs attention only');
      expect(find.text('Product inherit'), findsNothing);
      expect(find.text('Product none'), findsNothing);
      expect(find.text('Product bar'), findsOneWidget);
      expect(find.text('Product missing'), findsOneWidget);
      expect(r.requests.length, 1);
    },
  );
  testWidgets(
    'failed refresh is retryable without escaping; partial response is error',
    (t) async {
      final r = _Reader();
      await t.pumpWidget(_app(r, _first));
      await _tap(t, 'Check routes on this page');
      r.response = (_) async => throw StateError('failed');
      await _tap(t, 'Refresh route check');
      expect(find.text('Could not load'), findsOneWidget);
      r.response = (_) async => {};
      await _tap(t, 'Retry');
      expect(find.text('Could not load'), findsOneWidget);
      r.response = null;
      await _tap(t, 'Retry');
      expect(find.text('4 products · 2 need attention'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'replacing loaded page while pending drops old results and closes',
    (t) async {
      final r = _Reader();
      final pending = Completer<Map<String, ProductRoutePreview>>();
      r.response = (_) => pending.future;
      await t.pumpWidget(_app(r, _first));
      await _tap(t, 'Check routes on this page', settle: false);
      expect(r.requests.length, 1);
      final next = ProductPage([_product('new', 'menu')], null);
      await t.pumpWidget(_app(r, next));
      await t.pumpAndSettle();
      pending.complete({
        'inherit': const ProductRoutePreview(
          ProductRouteSource.category,
          ProductRouteState.station,
          stationName: 'old',
        ),
      });
      await t.pumpAndSettle();
      expect(find.text('Check routes on this page'), findsOneWidget);
      expect(find.text('old'), findsNothing);
      r.response = null;
      await _tap(t, 'Check routes on this page');
      expect(r.requests.last.single.productId, 'new');
      expect(find.text('Product new'), findsOneWidget);
      expect(find.text('Product inherit'), findsNothing);
    },
  );
  testWidgets(
    'local page of inspection caps rendering even with 25 loaded products',
    (t) async {
      final r = _Reader();
      final products = ProductPage([
        for (var i = 0; i < 25; i++) _product('food-$i', 'menu'),
      ], null);
      await t.pumpWidget(_app(r, products));
      await _tap(t, 'Check routes on this page');
      expect(r.requests.single.length, 25);
      expect(find.text('Product food-10'), findsNothing);
      await _tap(t, 'Next checks');
      expect(find.text('Product food-10'), findsOneWidget);
      expect(find.text('Product food-0'), findsNothing);
      expect(r.requests.length, 1);
    },
  );
}
