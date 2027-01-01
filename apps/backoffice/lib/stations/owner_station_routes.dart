import '../auth/owner_gateway.dart';
import '../products/owner_product_detail.dart';

enum RouteTargetKind { category, product }

enum ConfiguredRouteKind {
  station,
  inactiveStation,
  unresolvedStation,
  noProduction,
  inheritCategory,
}

final class ConfiguredRoute {
  const ConfiguredRoute(
    this.target,
    this.id,
    this.kind,
    this.version, {
    this.stationId,
    this.stationName,
  });
  final RouteTargetKind target;
  final String id;
  final ConfiguredRouteKind kind;
  final int version;
  final String? stationId, stationName;
}

abstract interface class OwnerStationRoutesReader {
  Future<List<ConfiguredRoute>> readStationRoutes();
  Future<String> readRouteTargetName(ConfiguredRoute route);
}

/// Existing selected-branch configuration only, not live order routing.
final class OwnerStationRoutes implements OwnerStationRoutesReader {
  const OwnerStationRoutes(this.read);
  final Future<Map<String, Object?>> Function(String path) read;
  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  @override
  Future<List<ConfiguredRoute>> readStationRoutes() async {
    final data = await read('/v1/station-routes');
    final stations = <String, (String, bool)>{};
    for (final row in _rows(data['stations'])) {
      final id = _id(row['id']);
      final name = row['name'];
      if (stations.containsKey(id) || name is! String || name.trim().isEmpty) {
        throw _invalid;
      }
      _version(row['version']);
      stations[id] = (name, _bool(row['active']));
    }
    final result = <ConfiguredRoute>[];
    for (final target in RouteTargetKind.values) {
      final ids = <String>{};
      final key = target == RouteTargetKind.category
          ? 'category_routes'
          : 'product_routes';
      for (final row in _rows(data[key])) {
        final id = _id(row['target_id']);
        if (!ids.add(id) || !row.containsKey('station_id')) throw _invalid;
        final stationId = row['station_id'] == null
            ? null
            : _id(row['station_id']);
        final required = _bool(row['production_required']);
        final inherit =
            target == RouteTargetKind.product && _bool(row['inherit_category']);
        if (required != (stationId != null) || (inherit && required)) {
          throw _invalid;
        }
        final station = stations[stationId];
        final kind = inherit
            ? ConfiguredRouteKind.inheritCategory
            : !required
            ? ConfiguredRouteKind.noProduction
            : station == null
            ? ConfiguredRouteKind.unresolvedStation
            : station.$2
            ? ConfiguredRouteKind.station
            : ConfiguredRouteKind.inactiveStation;
        result.add(
          ConfiguredRoute(
            target,
            id,
            kind,
            _version(row['version']),
            stationId: stationId,
            stationName: station?.$1,
          ),
        );
      }
    }
    return List.unmodifiable(result);
  }

  @override
  Future<String> readRouteTargetName(ConfiguredRoute route) async {
    final id = _id(route.id);
    final detail = OwnerProductDetail(read);
    return route.target == RouteTargetKind.category
        ? detail.readProductCategoryName(id)
        : (await detail.readProductDetail(id)).name;
  }

  static Iterable<Map<String, Object?>> _rows(Object? value) sync* {
    if (value is! List<Object?>) throw _invalid;
    for (final row in value) {
      if (row is! Map<String, Object?>) throw _invalid;
      yield row;
    }
  }

  static String _id(Object? value) {
    if (value is String &&
        _uuid.hasMatch(value) &&
        value != '00000000-0000-0000-0000-000000000000') {
      return value;
    }
    throw _invalid;
  }

  static bool _bool(Object? value) {
    if (value is bool) return value;
    throw _invalid;
  }

  static int _version(Object? value) {
    if (value is int && value >= 1 && value <= 9007199254740991) return value;
    throw _invalid;
  }
}
