import '../auth/owner_gateway.dart';

final class StationInventoryRow {
  const StationInventoryRow({
    required this.id,
    required this.name,
    required this.iconKey,
    required this.targetSeconds,
    required this.kdsEnabled,
    required this.active,
    required this.version,
  });

  final String id, name, iconKey;
  final int targetSeconds, version;
  final bool kdsEnabled, active;
}

abstract interface class OwnerStationInventoryReader {
  Future<List<StationInventoryRow>> readStations();
}

/// The existing branch-scoped response is an array without a page cursor.
final class OwnerStationInventory implements OwnerStationInventoryReader {
  const OwnerStationInventory(this.read);

  final Future<Object?> Function(String path) read;

  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _icon = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  @override
  Future<List<StationInventoryRow>> readStations() async {
    final data = await read('/v1/stations');
    if (data is! List<Object?>) throw _invalid;
    final ids = <String>{};
    final stations = <StationInventoryRow>[];
    for (final row in data) {
      if (row is! Map<String, Object?>) throw _invalid;
      final id = row['id'];
      final name = row['name'];
      final icon = row['icon_key'];
      final target = row['target_seconds'];
      final kds = row['kds_enabled'];
      final active = row['active'];
      final version = row['version'];
      if (id is! String ||
          !_uuid.hasMatch(id) ||
          id == '00000000-0000-0000-0000-000000000000' ||
          !ids.add(id) ||
          name is! String ||
          name.trim().isEmpty ||
          icon is! String ||
          !_icon.hasMatch(icon) ||
          target is! int ||
          target < 1 ||
          target > 2147483647 ||
          kds is! bool ||
          active is! bool ||
          version is! int ||
          version < 1 ||
          version > 9007199254740991) {
        throw _invalid;
      }
      // The route may include assignments. Project only configuration fields.
      stations.add(
        StationInventoryRow(
          id: id,
          name: name,
          iconKey: icon,
          targetSeconds: target,
          kdsEnabled: kds,
          active: active,
          version: version,
        ),
      );
    }
    return List.unmodifiable(stations);
  }
}
