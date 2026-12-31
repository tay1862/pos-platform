import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/auth/owner_business_catalog.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';

void main() {
  test(
    'uses current business and branch page fields and exact query names',
    () async {
      final requests = <Uri>[];
      final reader = OwnerBusinessCatalog((path) async {
        final uri = Uri.parse(path);
        requests.add(uri);
        if (uri.path == '/v1/tenants') {
          return {
            'items': [
              {'id': 'tenant-a', 'name': 'Business A', 'default_locale': 'lo'},
            ],
            'next_after': uri.queryParameters['after'] == null
                ? 'tenant-a'
                : null,
          };
        }
        return {
          'items': [
            {
              'id': 'store-a',
              'name': 'Branch A',
              'currency': 'LAK',
              'timezone': 'Asia/Vientiane',
              'day_cutoff': '04:00:00',
            },
          ],
          'next_after': uri.queryParameters['after'] == null ? 'store-a' : null,
        };
      });
      final businesses = await reader.businesses();
      expect(businesses.items.single.name, 'Business A');
      expect(businesses.next, 'tenant-a');
      await reader.businesses(after: businesses.next);
      final business = businesses.items.single;
      final stores = await reader.stores(business);
      expect(stores.items.single.id, (
        tenantId: 'tenant-a',
        storeId: 'store-a',
      ));
      expect(stores.items.single.tenantName, 'Business A');
      expect(stores.next, 'store-a');
      expect((await reader.stores(business, after: stores.next)).next, isNull);
      expect(requests.map((r) => r.path), [
        '/v1/tenants',
        '/v1/tenants',
        '/v1/stores',
        '/v1/stores',
      ]);
      expect(requests.map((r) => r.queryParameters), [
        {'limit': '25'},
        {'limit': '25', 'after': 'tenant-a'},
        {'limit': '25', 'tenant_id': 'tenant-a'},
        {'limit': '25', 'tenant_id': 'tenant-a', 'after': 'store-a'},
      ]);
    },
  );

  test(
    'empty pages are supported; obsolete or incomplete shapes reject',
    () async {
      final empty = OwnerBusinessCatalog(
        (_) async => {'items': [], 'next_after': null},
      );
      expect((await empty.businesses()).items, isEmpty);
      expect(
        (await empty.stores(const OwnerBusiness('tenant-a', 'A'))).items,
        isEmpty,
      );
      final old = OwnerBusinessCatalog(
        (_) async => {'items': [], 'next': null},
      );
      await expectLater(old.businesses(), throwsA(isA<OwnerAuthFailure>()));
      final malformed = OwnerBusinessCatalog(
        (_) async => {
          'items': [
            {'store_id': 'old', 'store_name': 'Old'},
          ],
          'next_after': null,
        },
      );
      await expectLater(
        malformed.stores(const OwnerBusiness('tenant-a', 'A')),
        throwsA(isA<OwnerAuthFailure>()),
      );
    },
  );
}
