import '../auth/owner_gateway.dart';

enum CatalogConfigurationKind { categories, modifiers }

sealed class CatalogConfigurationRecord {
  const CatalogConfigurationRecord(this.id, this.name, this.version);
  final String id, name;
  final int version;
}

final class CategorySettings extends CatalogConfigurationRecord {
  const CategorySettings(
    super.id,
    super.name,
    super.version, {
    required this.sortOrder,
    required this.archived,
  });
  final int sortOrder;
  final bool archived;
}

final class ModifierOptionSettings {
  const ModifierOptionSettings(
    this.id,
    this.name,
    this.priceDeltaLak,
    this.active,
  );
  final String id, name;
  final int priceDeltaLak;
  final bool active;
}

final class ModifierGroupSettings extends CatalogConfigurationRecord {
  const ModifierGroupSettings(
    super.id,
    super.name,
    super.version, {
    required this.minSelect,
    required this.maxSelect,
    required this.options,
  });
  final int minSelect, maxSelect;
  final List<ModifierOptionSettings> options;
}

final class CatalogConfigurationPage {
  const CatalogConfigurationPage(this.items, this.next);
  final List<CatalogConfigurationRecord> items;
  final String? next;
}

abstract interface class OwnerCatalogConfigurationReader {
  Future<CatalogConfigurationPage> readCatalogConfiguration(
    CatalogConfigurationKind kind, {
    String? after,
    int? limit,
  });
}

abstract interface class OwnerModifierGroupDetailReader {
  Future<ModifierGroupSettings> readModifierGroupDetails(String id);
}

final class OwnerCatalogConfiguration
    implements OwnerCatalogConfigurationReader, OwnerModifierGroupDetailReader {
  const OwnerCatalogConfiguration(this.read);

  final Future<Map<String, Object?>> Function(String path) read;

  @override
  Future<CatalogConfigurationPage> readCatalogConfiguration(
    CatalogConfigurationKind kind, {
    String? after,
    int? limit,
  }) async {
    final pageSize =
        limit ?? (kind == CatalogConfigurationKind.categories ? 25 : 5);
    if (pageSize < 1 || pageSize > 25) throw _invalid;
    final resource = switch (kind) {
      CatalogConfigurationKind.categories => 'categories',
      CatalogConfigurationKind.modifiers => 'modifier-groups',
    };
    final result = await read(
      Uri(
        path: '/v1/$resource',
        queryParameters: {'limit': '$pageSize', 'after': ?after},
      ).toString(),
    );
    final raw = result['items'];
    if (raw is! List<Object?> ||
        raw.length > pageSize ||
        !result.containsKey('next')) {
      throw _invalid;
    }
    final items = <CatalogConfigurationRecord>[];
    final ids = <String>{};
    for (final value in raw) {
      final row = _object(value);
      final id = _text(row['id']);
      final name = _text(row['name']);
      final version = _integer(row['version'], min: 1);
      if (!ids.add(id)) throw _invalid;
      switch (kind) {
        case CatalogConfigurationKind.categories:
          items.add(
            CategorySettings(
              id,
              name,
              version,
              sortOrder: _integer(
                row['sort_order'],
                min: -2147483648,
                max: 2147483647,
              ),
              archived: _flag(row['archived']),
            ),
          );
        case CatalogConfigurationKind.modifiers:
          items.add(_modifierGroup(row, id, name, version));
      }
    }
    final next = result['next'] == null ? null : _text(result['next']);
    if (next != null && (items.isEmpty || next == after)) throw _invalid;
    return CatalogConfigurationPage(List.unmodifiable(items), next);
  }

  @override
  Future<ModifierGroupSettings> readModifierGroupDetails(String id) async {
    final row = await read(
      Uri(pathSegments: ['', 'v1', 'modifier-groups', id]).toString(),
    );
    if (row['id'] != id) throw _invalid;
    return _modifierGroup(
      row,
      id,
      _text(row['name']),
      _integer(row['version'], min: 1),
    );
  }

  // The list and detail paths use the same server record and validation.
  static ModifierGroupSettings _modifierGroup(
    Map<String, Object?> row,
    String id,
    String name,
    int version,
  ) {
    final min = _integer(row['min_select'], max: 2147483647);
    final max = _integer(row['max_select'], min: min, max: 2147483647);
    final options = row['options'];
    if (options is! List<Object?> || max > options.length) throw _invalid;
    final optionIds = <String>{};
    final decoded = <ModifierOptionSettings>[];
    for (final value in options) {
      final option = _object(value);
      final optionId = _text(option['id']);
      if (!optionIds.add(optionId)) throw _invalid;
      decoded.add(
        ModifierOptionSettings(
          optionId,
          _text(option['name']),
          _integer(option['price_delta_lak'], min: -9007199254740991),
          _flag(option['active']),
        ),
      );
    }
    if (min > decoded.where((option) => option.active).length) throw _invalid;
    return ModifierGroupSettings(
      id,
      name,
      version,
      minSelect: min,
      maxSelect: max,
      options: List.unmodifiable(decoded),
    );
  }

  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);

  static Map<String, Object?> _object(Object? value) {
    if (value is Map<String, Object?>) return value;
    throw _invalid;
  }

  static String _text(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    throw _invalid;
  }

  static bool _flag(Object? value) {
    if (value is bool) return value;
    throw _invalid;
  }

  static int _integer(
    Object? value, {
    int min = 0,
    int max = 9007199254740991,
  }) {
    if (value is int && value >= min && value <= max) return value;
    throw _invalid;
  }
}
