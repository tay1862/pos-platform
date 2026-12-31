import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/products/owner_product_detail.dart';

Map<String, Object?> _settings({
  String? image = 'synthetic-private-reference',
  int? override = 0,
}) => {
  'id': 'product-a',
  'name': 'ອາຫານ',
  'sku': 'food-a',
  'barcode': '010409',
  'category_id': 'category-a',
  'image_key': image,
  'base_price_lak': 25000,
  'tax_profile_id': null,
  'modifier_group_ids': ['modifier-a', 'modifier-b'],
  'archived': true,
  'version': 7,
  'branch': {'version': 2, 'price_override_lak': override, 'available': false},
};

void main() {
  test(
    'decodes ProductSettings and existing category and modifier name reads',
    () async {
      final calls = <String>[];
      final adapter = OwnerProductDetail((path) async {
        calls.add(path);
        return switch (path) {
          '/v1/products/product-a' => _settings(),
          '/v1/categories/category-a' => {'id': 'category-a', 'name': 'ອາຫານ'},
          '/v1/modifier-groups/modifier-a' => {
            'id': 'modifier-a',
            'name': 'ຕົວເລືອກ',
          },
          _ => throw StateError('Unexpected fixture path'),
        };
      });
      final product = await adapter.readProductDetail('product-a');
      expect(product.name, 'ອາຫານ');
      expect(product.sku, 'food-a');
      expect(product.barcode, '010409');
      expect(product.basePriceLak, 25000);
      expect(product.effectivePriceLak, 0);
      expect(product.version, 7);
      expect(product.branch.version, 2);
      expect(product.archived, isTrue);
      expect(product.branch.available, isFalse);
      expect(product.hasImage, isTrue);
      expect(product.modifierGroupIds, ['modifier-a', 'modifier-b']);
      expect(
        await adapter.readProductCategoryName(product.categoryId),
        'ອາຫານ',
      );
      expect(
        await adapter.readModifierGroupName(product.modifierGroupIds.first),
        'ຕົວເລືອກ',
      );
      expect(calls, [
        '/v1/products/product-a',
        '/v1/categories/category-a',
        '/v1/modifier-groups/modifier-a',
      ]);
    },
  );

  test(
    'null override falls back to base price and null media is absent',
    () async {
      final adapter = OwnerProductDetail(
        (_) async => _settings(image: null, override: null),
      );
      final product = await adapter.readProductDetail('product-a');
      expect(product.effectivePriceLak, 25000);
      expect(product.hasImage, isFalse);
    },
  );

  test(
    'rejects a mismatched ID and malformed price, version or modifiers',
    () async {
      for (final patch in <Map<String, Object?>>[
        {'id': 'other'},
        {'base_price_lak': -1},
        {'base_price_lak': 9007199254740992},
        {'version': 0},
        {
          'modifier_group_ids': [1],
        },
        {
          'branch': {'version': 0, 'available': false},
        },
      ]) {
        final adapter = OwnerProductDetail(
          (_) async => {..._settings(), ...patch},
        );
        await expectLater(
          adapter.readProductDetail('product-a'),
          throwsA(isA<OwnerAuthFailure>()),
        );
      }
      final badReference = OwnerProductDetail(
        (_) async => {'id': 'different', 'name': 'Other'},
      );
      await expectLater(
        badReference.readModifierGroupName('modifier-a'),
        throwsA(isA<OwnerAuthFailure>()),
      );
    },
  );
}
