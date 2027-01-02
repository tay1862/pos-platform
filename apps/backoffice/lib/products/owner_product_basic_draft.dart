import 'owner_product_detail.dart';

enum ProductStationMode { inheritCategory, noProduction, station }

typedef ProductStationDraft = ({ProductStationMode mode, String? stationId});

/// Local-only product edit inputs with a snapshot of the ordered modifier IDs.
final class ProductBasicDraft {
  ProductBasicDraft({
    required this.version,
    required this.name,
    required this.sku,
    required this.barcode,
    required this.price,
    required this.categoryId,
    Iterable<String> modifierGroupIds = const [],
    this.stationDraft,
  }) : modifierGroupIds = distinctModifierGroupIds(modifierGroupIds);

  factory ProductBasicDraft.fromProduct(ProductSettings product) =>
      ProductBasicDraft(
        version: product.version,
        name: product.name,
        sku: product.sku,
        barcode: product.barcode ?? '',
        price: '${product.basePriceLak}',
        categoryId: product.categoryId,
        modifierGroupIds: product.modifierGroupIds,
      );

  final int version;
  final String name, sku, barcode, price, categoryId;
  final List<String> modifierGroupIds;
  final ProductStationDraft? stationDraft;

  bool matchesProduct(ProductSettings product) =>
      stationDraft == null &&
      version == product.version &&
      name == product.name &&
      sku == product.sku &&
      barcode == (product.barcode ?? '') &&
      price == '${product.basePriceLak}' &&
      categoryId == product.categoryId &&
      sameIdOrder(modifierGroupIds, product.modifierGroupIds);

  String get normalizedSku => sku.trim().toLowerCase();

  int? get wholeLak {
    if (!RegExp(r'^[0-9]+$').hasMatch(price)) return null;
    final amount = int.tryParse(price);
    return amount != null && amount <= 9007199254740991 ? amount : null;
  }

  static List<String> distinctModifierGroupIds(Iterable<String> ids) {
    final seen = <String>{};
    return List<String>.unmodifiable([
      for (final id in ids)
        if (id.trim().isNotEmpty && seen.add(id)) id,
    ]);
  }

  static bool sameIdOrder(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return false;
    }
    return true;
  }

  static bool validText(String value, int max, {bool optional = false}) {
    final text = value.trim();
    return (optional || text.isNotEmpty) &&
        text.runes.length <= max &&
        !text.runes.any(
          (rune) => rune < 0x20 || (rune >= 0x7f && rune <= 0x9f),
        );
  }
}
