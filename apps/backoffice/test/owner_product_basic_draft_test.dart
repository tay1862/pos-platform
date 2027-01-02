import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/products/owner_product_basic_draft.dart';
import 'package:pos_backoffice/products/owner_product_detail.dart';

ProductBasicDraft _draft(
  String price, {
  List<String> modifierGroupIds = const [],
}) => ProductBasicDraft(
  version: 4,
  name: 'ອາຫານ',
  sku: 'fixture',
  barcode: '',
  price: price,
  categoryId: 'fixture-category',
  modifierGroupIds: modifierGroupIds,
);

ProductSettings _product({
  int version = 4,
  String name = 'ອາຫານ',
  String sku = 'fixture',
  String? barcode,
  int basePriceLak = 25000,
  String categoryId = 'fixture-category',
  List<String> modifierGroupIds = const [],
}) => ProductSettings(
  id: 'product-1',
  name: name,
  sku: sku,
  barcode: barcode,
  categoryId: categoryId,
  basePriceLak: basePriceLak,
  hasImage: false,
  modifierGroupIds: modifierGroupIds,
  archived: false,
  version: version,
  branch: const BranchProductSettings(
    version: 1,
    available: true,
    priceOverrideLak: null,
  ),
);

void main() {
  test('direct drafts snapshot distinct modifier IDs in first-seen order', () {
    final source = ['group-b', '', 'group-a', 'group-b', '  ', 'group-c'];
    final draft = ProductBasicDraft(
      version: 4,
      name: 'ອາຫານ',
      sku: 'fixture',
      barcode: '',
      price: '25000',
      categoryId: 'fixture-category',
      modifierGroupIds: source,
    );

    source[0] = 'changed';
    source.add('group-d');
    expect(draft.modifierGroupIds, ['group-b', 'group-a', 'group-c']);
    expect(() => draft.modifierGroupIds.add('group-e'), throwsUnsupportedError);
  });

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

  test('matchesProduct detects exact baseline and any field, modifier, or version delta', () {
    final baseline = _product(modifierGroupIds: const ['group-a', 'group-b']);
    expect(
      ProductBasicDraft.fromProduct(baseline).matchesProduct(baseline),
      isTrue,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-a', 'group-b'],
      ).matchesProduct(baseline),
      isTrue,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-b', 'group-a'],
      ).matchesProduct(baseline),
      isFalse,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-a'],
      ).matchesProduct(baseline),
      isFalse,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-a', 'group-b', 'group-c'],
      ).matchesProduct(baseline),
      isFalse,
    );
    expect(
      _draft(
        '25001',
        modifierGroupIds: const ['group-a', 'group-b'],
      ).matchesProduct(baseline),
      isFalse,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-a', 'group-b'],
      ).matchesProduct(
        _product(version: 5, modifierGroupIds: const ['group-a', 'group-b']),
      ),
      isFalse,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-a', 'group-b'],
      ).matchesProduct(
        _product(name: 'ອື່ນ', modifierGroupIds: const ['group-a', 'group-b']),
      ),
      isFalse,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-a', 'group-b'],
      ).matchesProduct(
        _product(sku: 'other', modifierGroupIds: const ['group-a', 'group-b']),
      ),
      isFalse,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-a', 'group-b'],
      ).matchesProduct(
        _product(
          barcode: '007',
          modifierGroupIds: const ['group-a', 'group-b'],
        ),
      ),
      isFalse,
    );
    expect(
      _draft(
        '25000',
        modifierGroupIds: const ['group-a', 'group-b'],
      ).matchesProduct(
        _product(
          categoryId: 'other-category',
          modifierGroupIds: const ['group-a', 'group-b'],
        ),
      ),
      isFalse,
    );
  });

  test('distinctModifierGroupIds preserves order, drops blanks/duplicates, and stays immutable', () {
    final source = ['group-a', '', '  ', 'group-b', 'group-a', 'group-c'];
    final draft = ProductBasicDraft.fromProduct(
      _product(modifierGroupIds: source),
    );
    expect(draft.modifierGroupIds, ['group-a', 'group-b', 'group-c']);
    source.add('group-d');
    expect(draft.modifierGroupIds, ['group-a', 'group-b', 'group-c']);
    expect(() => draft.modifierGroupIds.add('group-e'), throwsUnsupportedError);
  });
}
