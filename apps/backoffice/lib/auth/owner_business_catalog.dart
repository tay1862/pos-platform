import 'owner_gateway.dart';

abstract interface class OwnerStoreProfileReader {
  Future<String> readSelectedStoreName(StoreRef store);
}

/// Current business/branch discovery contract. The supplied reader is the
/// existing same-origin Owner transport; it returns the server's data object.
final class OwnerBusinessCatalog {
  const OwnerBusinessCatalog(this.read);

  final Future<Map<String, Object?>> Function(String path) read;

  Future<OwnerBusinessPage> businesses({String? after}) async {
    final data = await read(_path('/v1/tenants', after: after));
    return OwnerBusinessPage(
      _rows(data)
          .map((item) => OwnerBusiness(_text(item['id']), _text(item['name'])))
          .toList(growable: false),
      _next(data),
    );
  }

  Future<OwnerStorePage> stores(OwnerBusiness business, {String? after}) async {
    final data = await read(
      _path('/v1/stores', tenantId: business.id, after: after),
    );
    return OwnerStorePage(
      _rows(data)
          .map(
            (item) => OwnerStore(
              (tenantId: business.id, storeId: _text(item['id'])),
              business.name,
              _text(item['name']),
            ),
          )
          .toList(growable: false),
      _next(data),
    );
  }

  Future<String> readSelectedStoreName(StoreRef store) async {
    final path = Uri(pathSegments: ['', 'v1', 'stores', store.storeId]);
    final data = await read(path.toString());
    if (data['id'] != store.storeId) {
      throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    }
    final name = _text(data['name']).trim();
    if (name.isEmpty) {
      throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    }
    return name;
  }

  static String _path(String path, {String? tenantId, String? after}) => Uri(
    path: path,
    queryParameters: {'limit': '25', 'tenant_id': ?tenantId, 'after': ?after},
  ).toString();

  static List<Map<String, Object?>> _rows(Map<String, Object?> data) {
    final rows = data['items'];
    if (rows is! List<Object?>) {
      throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    }
    return rows
        .map((row) {
          if (row is! Map) {
            throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
          }
          return Map<String, Object?>.from(row);
        })
        .toList(growable: false);
  }

  static String? _next(Map<String, Object?> data) {
    if (!data.containsKey('next_after')) {
      throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    }
    final next = data['next_after'];
    return next == null ? null : _text(next);
  }

  static String _text(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
  }
}
