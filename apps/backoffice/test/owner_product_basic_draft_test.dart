import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/products/owner_product_basic_draft.dart';
import 'package:pos_backoffice/products/owner_product_detail.dart';

ProductBasicDraft _draft(String price) => ProductBasicDraft(
  version: 4,
  name: 'ອາຫານ',
  sku: 'fixture',
  barcode: '',
  price: price,
  categoryId: 'fixture-category',
);

ProductSettings _product({
  int version = 4,
  String name = 'ອາຫານ',
  String sku = 'fixture',
  String? barcode,
  int basePriceLak = 25000,
  String categoryId = 'fixture-category',
}) => ProductSettings(
  id: 'product-1',
  name: name,
  sku: sku,
  barcode: barcode,
  categoryId: categoryId,
  basePriceLak: basePriceLak,
  hasImage: false,
  modifierGroupIds: const [],
  archived: false,
  version: version,
  branch: const BranchProductSettings(
    version: 1,
    available: true,
    priceOverrideLak: null,
  ),
);

void main() {
  test('whole-LAK price accepts zero and the exact amount bound', () {
    expect(_draft('0').wholeLak, 0);
    expect(_draft('9007199254740991').wholeLak, 9007199254740991);
    for (final price in [
      '',
      '-1',
      '0.25',
      '1,000',
      '1e3',
      '9007199254740992',
    ]) {
      expect(_draft(price).wholeLak, isNull);
    }
  });

  test(
    'multilingual text validates length and preserves optional empty barcode',
    () {
      expect(ProductBasicDraft.validText('ອາຫານ อาหาร Curry', 80), isTrue);
      expect(ProductBasicDraft.validText(' ', 80), isFalse);
      expect(ProductBasicDraft.validText('', 80, optional: true), isTrue);
      expect(ProductBasicDraft.validText('a\nb', 80), isFalse);
      expect(
        ProductBasicDraft.validText(List.filled(81, 'ກ').join(), 80),
        isFalse,
      );
    },
  );

  test(
    'matchesProduct detects exact baseline and any field or version delta',
    () {
      final baseline = _product();
      expect(
        ProductBasicDraft.fromProduct(baseline).matchesProduct(baseline),
        isTrue,
      );
      expect(_draft('25000').matchesProduct(baseline), isTrue);
      expect(_draft('25001').matchesProduct(baseline), isFalse);
      expect(_draft('25000').matchesProduct(_product(version: 5)), isFalse);
      expect(_draft('25000').matchesProduct(_product(name: 'ອື່ນ')), isFalse);
      expect(_draft('25000').matchesProduct(_product(sku: 'other')), isFalse);
      expect(_draft('25000').matchesProduct(_product(barcode: '007')), isFalse);
      expect(
        _draft('25000').matchesProduct(_product(categoryId: 'other-category')),
        isFalse,
      );
    },
  );
}
