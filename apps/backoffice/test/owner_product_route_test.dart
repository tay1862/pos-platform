import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/products/owner_product_route.dart';

Map<String, Object?> _route(
  String target,
  String? station, {
  bool required = true,
  bool? inherit,
}) => {
  'target_id': target,
  'station_id': station,
  'production_required': required,
  'version': 3,
  if (inherit != null) 'inherit_category': inherit,
};

Map<String, Object?> _data({
  List<Map<String, Object?>> category = const [],
  List<Map<String, Object?>> product = const [],
}) => {
  'stations': [
    {'id': 'kitchen', 'name': 'Kitchen', 'active': true, 'version': 1},
    {'id': 'bar', 'name': 'Bar', 'active': false, 'version': 2},
  ],
  'category_routes': category,
  'product_routes': product,
};

void main() {
  test('category default and explicit inherit use active station', () async {
    for (final product in [
      <Map<String, Object?>>[],
      [_route('food', null, required: false, inherit: true)],
    ]) {
      final adapter = OwnerProductRoute((path) async {
        expect(path, '/v1/station-routes');
        return _data(category: [_route('menu', 'kitchen')], product: product);
      });
      final route = await adapter.readProductRoute('food', 'menu');
      expect(route.source, ProductRouteSource.category);
      expect(route.state, ProductRouteState.station);
      expect(route.stationName, 'Kitchen');
      expect(route.version, 3);
    }
  });

  test('explicit override takes precedence including no-production', () async {
    final adapter = OwnerProductRoute(
      (_) async => _data(
        category: [_route('menu', 'kitchen')],
        product: [_route('food', null, required: false, inherit: false)],
      ),
    );
    final route = await adapter.readProductRoute('food', 'menu');
    expect(route.source, ProductRouteSource.product);
    expect(route.state, ProductRouteState.noProduction);
    expect(route.stationName, isNull);
  });

  test('inactive, absent and unknown destination stay distinct', () async {
    for (final station in ['bar', 'missing', null]) {
      final adapter = OwnerProductRoute(
        (_) async => _data(product: [_route('food', station, inherit: false)]),
      );
      final route = await adapter.readProductRoute('food', 'menu');
      expect(route.source, ProductRouteSource.product);
      expect(
        route.state,
        station == 'bar'
            ? ProductRouteState.inactiveStation
            : ProductRouteState.unconfigured,
      );
      expect(route.stationId, station);
    }
    final missing = await OwnerProductRoute((_) async => _data())
        .readProductRoute('food', 'menu');
    expect(missing.source, ProductRouteSource.missing);
    expect(missing.state, ProductRouteState.unconfigured);
  });

  test('malformed or duplicate target does not imply a destination', () async {
    final adapter = OwnerProductRoute(
      (_) async => _data(
        product: [
          _route('food', 'kitchen', inherit: false),
          _route('food', 'bar', inherit: false),
        ],
      ),
    );
    await expectLater(
      adapter.readProductRoute('food', 'menu'),
      throwsA(isA<OwnerAuthFailure>()),
    );
    final malformed = OwnerProductRoute(
      (_) async => {
        ..._data(),
        'product_routes': [_route('food', 'kitchen')],
      },
    );
    await expectLater(
      malformed.readProductRoute('food', 'menu'),
      throwsA(isA<OwnerAuthFailure>()),
    );
  });
}
