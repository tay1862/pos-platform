import '../auth/owner_gateway.dart';

enum ProductSort { id, name, sku, price }

final class ProductQuery {
  const ProductQuery({
    this.search = '',
    this.category,
    this.archived,
    this.available,
    this.sort = ProductSort.id,
    this.ascending = true,
    this.limit = 25,
    this.after,
  });

  final String search;
  final String? category, after;
  final bool? archived, available;
  final ProductSort sort;
  final bool ascending;
  final int limit;
}

final class ProductRow {
  const ProductRow({
    required this.id,
    required this.name,
    required this.sku,
    required this.category,
    required this.effectivePrice,
    required this.branchVersion,
    required this.archived,
    required this.available,
    this.barcode,
  });

  final String id, name, sku, category;
  final int effectivePrice, branchVersion;
  final bool archived, available;
  final String? barcode;
}

final class ProductPage {
  const ProductPage(this.items, this.next);
  final List<ProductRow> items;
  final String? next;
}

final class ProductCategory {
  const ProductCategory(this.id, this.name, {this.archived});
  final String id, name;
  final bool? archived;
}

final class ProductCategoryPage {
  const ProductCategoryPage(this.items, this.next);
  final List<ProductCategory> items;
  final String? next;
}

/// Optional catalog capability of the already selected Owner session.
abstract interface class OwnerProductReader {
  Future<ProductPage> readProducts(ProductQuery query);
  Future<ProductCategoryPage> readProductCategories({String? after});
}

final class OwnerProductCatalog implements OwnerProductReader {
  const OwnerProductCatalog(this.read);

  final Future<Map<String, Object?>> Function(String path) read;

  @override
  Future<ProductPage> readProducts(ProductQuery query) async {
    final data = await read(
      Uri(
        path: '/v1/products',
        queryParameters: {
          'limit': '${query.limit}',
          if (query.search.trim().isNotEmpty) 'query': query.search.trim(),
          'category_id': ?query.category,
          if (query.archived case final value?) 'archived': '$value',
          if (query.available case final value?) 'available': '$value',
          'sort': query.sort.name,
          'order': query.ascending ? 'asc' : 'desc',
          'after': ?query.after,
        },
      ).toString(),
    );
    return ProductPage(
      _items(data)
          .map((row) {
            final branch = _object(row['branch']);
            final override = branch['price_override_lak'];
            return ProductRow(
              id: _text(row['id']),
              name: _text(row['name']),
              sku: _text(row['sku']),
              category: _text(row['category_id']),
              barcode: _optionalText(row['barcode']),
              effectivePrice: _lak(override ?? row['base_price_lak']),
              branchVersion: _lak(branch['version']),
              archived: _flag(row['archived']),
              available: _flag(branch['available']),
            );
          })
          .toList(growable: false),
      _next(data),
    );
  }

  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) async {
    final data = await read(
      Uri(
        path: '/v1/categories',
        queryParameters: {'limit': '100', 'after': ?after},
      ).toString(),
    );
    return ProductCategoryPage(
      _items(data)
          .map(
            (row) => ProductCategory(
              _text(row['id']),
              _text(row['name']),
              archived: row.containsKey('archived')
                  ? _flag(row['archived'])
                  : null,
            ),
          )
          .toList(growable: false),
      _next(data),
    );
  }

  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);

  static Iterable<Map<String, Object?>> _items(Map<String, Object?> data) {
    final rows = data['items'];
    if (rows is! List<Object?>) throw _invalid;
    return rows.map(_object);
  }

  static Map<String, Object?> _object(Object? value) {
    if (value is Map<String, Object?>) return value;
    throw _invalid;
  }

  static String _text(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    throw _invalid;
  }

  static String? _optionalText(Object? value) =>
      value == null ? null : _text(value);

  static String? _next(Map<String, Object?> data) {
    if (!data.containsKey('next')) throw _invalid;
    return _optionalText(data['next']);
  }

  static bool _flag(Object? value) {
    if (value is bool) return value;
    throw _invalid;
  }

  static int _lak(Object? value) {
    if (value is int && value >= 0 && value <= 9007199254740991) return value;
    throw _invalid;
  }
}
