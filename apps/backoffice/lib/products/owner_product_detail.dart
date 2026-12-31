import '../auth/owner_gateway.dart';

/// The read-only part of ProductSettings used by the B03 detail panel.
final class ProductSettings {
  const ProductSettings({
    required this.id,
    required this.name,
    required this.sku,
    required this.categoryId,
    required this.basePriceLak,
    required this.hasImage,
    required this.modifierGroupIds,
    required this.archived,
    required this.version,
    required this.branch,
    this.barcode,
  });

  final String id, name, sku, categoryId;
  final String? barcode;
  final int basePriceLak, version;
  final bool hasImage, archived;
  final List<String> modifierGroupIds;
  final BranchProductSettings branch;

  int get effectivePriceLak => branch.priceOverrideLak ?? basePriceLak;
}

final class BranchProductSettings {
  const BranchProductSettings({
    required this.version,
    required this.available,
    required this.priceOverrideLak,
  });

  final int version;
  final bool available;
  final int? priceOverrideLak;
}

abstract interface class OwnerProductDetailReader {
  Future<ProductSettings> readProductDetail(String id);
  Future<String> readProductCategoryName(String id);
  Future<String> readModifierGroupName(String id);
}

final class OwnerProductDetail implements OwnerProductDetailReader {
  const OwnerProductDetail(this.read);

  final Future<Map<String, Object?>> Function(String path) read;

  @override
  Future<ProductSettings> readProductDetail(String id) async {
    final data = await _resource('products', id);
    final branch = data['branch'];
    final modifiers = data['modifier_group_ids'];
    if (branch is! Map<String, Object?> ||
        !branch.containsKey('price_override_lak') ||
        modifiers is! List<Object?>) {
      throw _invalid;
    }
    final override = branch['price_override_lak'];
    return ProductSettings(
      id: id,
      name: _text(data['name']),
      sku: _text(data['sku']),
      categoryId: _text(data['category_id']),
      barcode: _optionalText(data['barcode']),
      basePriceLak: _integer(data['base_price_lak']),
      hasImage: _optionalText(data['image_key']) != null,
      modifierGroupIds: List.unmodifiable(modifiers.map(_text)),
      archived: _flag(data['archived']),
      version: _integer(data['version'], minimum: 1),
      branch: BranchProductSettings(
        version: _integer(branch['version']),
        available: _flag(branch['available']),
        priceOverrideLak: override == null ? null : _integer(override),
      ),
    );
  }

  @override
  Future<String> readProductCategoryName(String id) async =>
      _text((await _resource('categories', id))['name']);

  @override
  Future<String> readModifierGroupName(String id) async =>
      _text((await _resource('modifier-groups', id))['name']);

  Future<Map<String, Object?>> _resource(String resource, String id) async {
    final path = Uri(pathSegments: ['', 'v1', resource, id]);
    final data = await read(path.toString());
    if (data['id'] != id) throw _invalid;
    return data;
  }

  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);

  static String _text(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    throw _invalid;
  }

  static String? _optionalText(Object? value) =>
      value == null ? null : _text(value);

  static bool _flag(Object? value) {
    if (value is bool) return value;
    throw _invalid;
  }

  static int _integer(Object? value, {int minimum = 0}) {
    if (value is int && value >= minimum && value <= 9007199254740991) {
      return value;
    }
    throw _invalid;
  }
}
