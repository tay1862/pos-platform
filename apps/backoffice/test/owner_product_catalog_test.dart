import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/products/owner_product_catalog.dart';

void main() {
  test(
    'catalog maps existing filters, cursor and selected-branch prices',
    () async {
      final row = <String, Object?>{
        'id': 'product-a',
        'name': 'ອາຫານ',
        'sku': 'FOOD',
        'barcode': '100',
        'category_id': 'category-a',
        'base_price_lak': 20000,
        'archived': true,
        'branch': {'version': 7, 'price_override_lak': 0, 'available': false},
      };
      final catalog = OwnerProductCatalog((path) async {
        final uri = Uri.parse(path);
        expect(uri.path, '/v1/products');
        expect(uri.queryParameters, {
          'query': 'ອາຫານ%_ & อาหาร',
          'category_id': 'category-a',
          'archived': 'false',
          'available': 'true',
          'sort': 'price',
          'order': 'desc',
          'limit': '50',
          'after': 'product-cursor',
        });
        return {
          'items': [
            row,
            {
              ...row,
              'id': 'product-b',
              'branch': {
                'version': 0,
                'price_override_lak': null,
                'available': true,
              },
            },
          ],
          'next': 'next-product',
        };
      });
      final page = await catalog.readProducts(
        const ProductQuery(
          search: '  ອາຫານ%_ & อาหาร  ',
          category: 'category-a',
          archived: false,
          available: true,
          sort: ProductSort.price,
          ascending: false,
          limit: 50,
          after: 'product-cursor',
        ),
      );
      expect(page.next, 'next-product');
      expect(page.items.map((row) => row.effectivePrice), [0, 20000]);
      expect(page.items.map((row) => row.available), [false, true]);
      expect(page.items.map((row) => row.branchVersion), [7, 0]);
      expect(page.items.first.archived, isTrue);
      expect(page.items.first.barcode, '100');
    },
  );

  test(
    'defaults omit filters and categories use the existing next cursor',
    () async {
      final catalog = OwnerProductCatalog((path) async {
        final uri = Uri.parse(path);
        if (uri.path == '/v1/products') {
          expect(uri.queryParameters, {
            'limit': '25',
            'sort': 'id',
            'order': 'asc',
          });
          return {'items': <Object?>[], 'next': null};
        }
        expect(uri.path, '/v1/categories');
        expect(uri.queryParameters, {
          'limit': '100',
          'after': 'category-anchor',
        });
        return {
          'items': [
            {'id': 'category-b', 'name': 'ອາຫານ'},
          ],
          'next': 'category-b',
        };
      });
      expect((await catalog.readProducts(const ProductQuery())).items, isEmpty);
      final categories = await catalog.readProductCategories(
        after: 'category-anchor',
      );
      expect(categories.items.single.id, 'category-b');
      expect(categories.items.single.name, 'ອາຫານ');
      expect(categories.next, 'category-b');
    },
  );

  test('malformed cursor fails instead of appearing as a last page', () async {
    final catalog = OwnerProductCatalog((_) async => {'items': [], 'next': 10});
    await expectLater(
      catalog.readProducts(const ProductQuery()),
      throwsA(isA<OwnerAuthFailure>()),
    );
  });
}
