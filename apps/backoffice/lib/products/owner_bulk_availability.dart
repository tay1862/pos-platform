import 'dart:math';

import '../auth/owner_gateway.dart';
import 'owner_product_catalog.dart';

final class BulkAvailabilityCommand {
  BulkAvailabilityCommand({
    required this.commandId,
    required this.scope,
    required Iterable<ProductRow> rows,
    required this.available,
  }) : rows = Map.unmodifiable({
         for (final row in rows) row.id: row.branchVersion,
       });

  final String commandId;
  final StoreRef scope;
  final Map<String, int> rows;
  final bool available;

  Map<String, Object?> toJson() => {
    'command_id': commandId,
    'expected_scope': {'tenant_id': scope.tenantId, 'store_id': scope.storeId},
    'rows': [
      for (final row in rows.entries)
        {'id': row.key, 'expected_version': row.value},
    ],
    'patch': {'available': available},
  };
}

abstract interface class OwnerBulkAvailabilityWriter {
  Future<void> saveAvailability(BulkAvailabilityCommand command);
}

final class OwnerBulkAvailability implements OwnerBulkAvailabilityWriter {
  const OwnerBulkAvailability(this.write);
  final Future<Object?> Function(String path, Map<String, Object?> body) write;

  @override
  Future<void> saveAvailability(BulkAvailabilityCommand command) async {
    if (command.rows.isEmpty ||
        command.rows.length > 50 ||
        command.rows.values.any(
          (version) => version < 0 || version >= 9007199254740991,
        )) {
      throw const OwnerAuthFailure(OwnerAuthIssue.denied);
    }
    final result = await write('/v1/products/bulk-update', command.toJson());
    if (result is! List || result.length != command.rows.length) throw _invalid;
    final remaining = Map.of(command.rows);
    for (final row in result) {
      if (row is! Map || row['id'] is! String) throw _invalid;
      final prior = remaining.remove(row['id']);
      if (prior == null ||
          row['version'] is! int ||
          row['version'] != prior + 1) {
        throw _invalid;
      }
    }
    if (remaining.isNotEmpty) throw _invalid;
  }

  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);
}

String newCatalogCommandId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
