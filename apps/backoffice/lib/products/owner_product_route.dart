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

/// One configuration read for the currently loaded product page, not a global
/// catalog scan. The caller provides the existing product and category IDs.
typedef RoutePageTarget = ({String productId, String categoryId});

abstract interface class OwnerProductPageRouteReader {
  Future<Map<String, ProductRoutePreview>> readProductPageRoutes(
    List<RoutePageTarget> targets,
  );
}

final class OwnerProductRoute
    implements OwnerProductRouteReader, OwnerProductPageRouteReader {
  const OwnerProductRoute(this.read);

  final Future<Map<String, Object?>> Function(String path) read;

  @override
  Future<ProductRoutePreview> readProductRoute(
    String productId,
    String categoryId,
  ) async {
    final snapshot = _RouteSnapshot(await read('/v1/station-routes'));
    return _preview(snapshot, productId, categoryId);
  }

  @override
  Future<Map<String, ProductRoutePreview>> readProductPageRoutes(
    List<RoutePageTarget> targets,
  ) async {
    // This is the API product page limit, not a bound on the full catalog.
    if (targets.length > 100) throw _invalid;
    final supplied = List<RoutePageTarget>.of(targets);
    final ids = <String>{};
    for (final target in supplied) {
      if (!ids.add(_text(target.productId))) throw _invalid;
      _text(target.categoryId);
    }
    if (supplied.isEmpty) return const {};
    final snapshot = _RouteSnapshot(await read('/v1/station-routes'));
    return Map.unmodifiable({
      for (final target in supplied)
        target.productId: _preview(
          snapshot,
          target.productId,
          target.categoryId,
        ),
    });
  }

  static ProductRoutePreview _preview(
    _RouteSnapshot snapshot,
    String productId,
    String categoryId,
  ) {
    final category = snapshot.categories[categoryId];
    final product = snapshot.products[productId];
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
    final station = stationId == null ? null : snapshot.stations[stationId];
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

  static Map<String, Map<String, Object?>> _index(
    List<Object?> rows,
    String key,
  ) {
    final result = <String, Map<String, Object?>>{};
    for (final row in rows) {
      if (row is! Map<String, Object?>) throw _invalid;
      final rowId = _text(row[key]);
      if (result.containsKey(rowId)) throw _invalid;
      result[rowId] = row;
    }
    return result;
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

// Index each row set once per response. Preserve the B03 decoder's lazy
// station-row lookup: station contents matter only for station routes.
final class _RouteSnapshot {
  _RouteSnapshot(Map<String, Object?> data)
    : _stationRows = OwnerProductRoute._rows(data['stations']),
      categories = OwnerProductRoute._index(
        OwnerProductRoute._rows(data['category_routes']),
        'target_id',
      ),
      products = OwnerProductRoute._index(
        OwnerProductRoute._rows(data['product_routes']),
        'target_id',
      );
  final List<Object?> _stationRows;
  final Map<String, Map<String, Object?>> categories, products;
  late final stations = OwnerProductRoute._index(_stationRows, 'id');
}
