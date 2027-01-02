import 'owner_product_detail.dart';

/// The five local-only inputs. The original ProductSettings stays untouched.
final class ProductBasicDraft {
  const ProductBasicDraft({
    required this.version,
    required this.name,
    required this.sku,
    required this.barcode,
    required this.price,
    required this.categoryId,
  });

  factory ProductBasicDraft.fromProduct(ProductSettings product) =>
      ProductBasicDraft(
        version: product.version,
        name: product.name,
        sku: product.sku,
        barcode: product.barcode ?? '',
        price: '${product.basePriceLak}',
        categoryId: product.categoryId,
      );

  final int version;
  final String name, sku, barcode, price, categoryId;

  bool matchesProduct(ProductSettings product) =>
      version == product.version &&
      name == product.name &&
      sku == product.sku &&
      barcode == (product.barcode ?? '') &&
      price == '${product.basePriceLak}' &&
      categoryId == product.categoryId;

  String get normalizedSku => sku.trim().toLowerCase();

  int? get wholeLak {
    if (!RegExp(r'^[0-9]+$').hasMatch(price)) return null;
    final amount = int.tryParse(price);
    return amount != null && amount <= 9007199254740991 ? amount : null;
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
