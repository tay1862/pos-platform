import '../auth/owner_gateway.dart';

enum ProductRouteSource { product, category, missing }

enum ProductRouteState { station, noProduction, unconfigured, inactiveStation }

/// Read-only interpretation of the current selected-branch configuration.
/// The server still decides and snapshots the route when an order is sent.
final class ProductRoutePreview {
  const ProductRoutePreview(
    this.source,
    this.state, {
    this.stationName,
    this.stationId,
    this.version,
  });

  final ProductRouteSource source;
  final ProductRouteState state;
  final String? stationName, stationId;
  final int? version;
}

abstract interface class OwnerProductRouteReader {
  Future<ProductRoutePreview> readProductRoute(
    String productId,
    String categoryId,
  );
}

final class OwnerProductRoute implements OwnerProductRouteReader {
  const OwnerProductRoute(this.read);

  final Future<Map<String, Object?>> Function(String path) read;

  @override
  Future<ProductRoutePreview> readProductRoute(
    String productId,
    String categoryId,
  ) async {
    final data = await read('/v1/station-routes');
    final stations = _rows(data['stations']);
    final category = _find(
      _rows(data['category_routes']),
      'target_id',
      categoryId,
    );
    final product = _find(
      _rows(data['product_routes']),
      'target_id',
      productId,
    );
    final override = product != null && !_flag(product['inherit_category']);
    final route = override ? product : category;
    if (route == null) {
      return const ProductRoutePreview(
        ProductRouteSource.missing,
        ProductRouteState.unconfigured,
      );
    }
    final source = override
        ? ProductRouteSource.product
        : ProductRouteSource.category;
    final version = _version(route['version']);
    if (!route.containsKey('station_id')) throw _invalid;
    final stationId = route['station_id'] == null
        ? null
        : _text(route['station_id']);
    if (!_flag(route['production_required'])) {
      return ProductRoutePreview(
        source,
        ProductRouteState.noProduction,
        version: version,
      );
    }
    final station = stationId == null ? null : _find(stations, 'id', stationId);
    if (station == null) {
      return ProductRoutePreview(
        source,
        ProductRouteState.unconfigured,
        stationId: stationId,
        version: version,
      );
    }
    return ProductRoutePreview(
      source,
      _flag(station['active'])
          ? ProductRouteState.station
          : ProductRouteState.inactiveStation,
      stationName: _text(station['name']),
      stationId: stationId,
      version: version,
    );
  }

  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);

  static List<Object?> _rows(Object? value) {
    if (value is List<Object?>) return value;
    throw _invalid;
  }

  static Map<String, Object?>? _find(
    List<Object?> rows,
    String key,
    String id,
  ) {
    Map<String, Object?>? match;
    final ids = <String>{};
    for (final row in rows) {
      if (row is! Map<String, Object?>) throw _invalid;
      final rowId = _text(row[key]);
      if (!ids.add(rowId)) throw _invalid;
      if (rowId == id) match = row;
    }
    return match;
  }

  static String _text(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    throw _invalid;
  }

  static bool _flag(Object? value) {
    if (value is bool) return value;
    throw _invalid;
  }

  static int _version(Object? value) {
    if (value is int && value >= 1 && value <= 9007199254740991) return value;
    throw _invalid;
  }
}
