import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/products/owner_product_basic_draft.dart';

ProductBasicDraft _draft(String price) => ProductBasicDraft(
  version: 4,
  name: 'ອາຫານ',
  sku: 'fixture',
  barcode: '',
  price: price,
  categoryId: 'fixture-category',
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
}
