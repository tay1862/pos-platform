import '../auth/owner_gateway.dart';

final class RegisterInventoryRow {
  const RegisterInventoryRow(this.id, this.name, this.active, this.version);

  final String id, name;
  final bool active;
  final int version;
}

final class RegisterInventoryPage {
  RegisterInventoryPage(List<RegisterInventoryRow> items, this.next)
    : items = List.unmodifiable(items);

  final List<RegisterInventoryRow> items;
  final String? next;
}

abstract interface class OwnerRegisterInventoryReader {
  Future<RegisterInventoryPage> readRegisters({String? after});
}

/// Existing selected-branch Owner read, not a financial/shift status or a
/// device binding. The response has no store ID; server scope remains decisive.
final class OwnerRegisterInventory implements OwnerRegisterInventoryReader {
  const OwnerRegisterInventory(this.read);

  static const pageSize = 25;
  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);
  static final _uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  final Future<Map<String, Object?>> Function(String path) read;

  @override
  Future<RegisterInventoryPage> readRegisters({String? after}) async {
    if (after != null) _uuid(after);
    final path = Uri(
      path: '/v1/registers',
      queryParameters: {'limit': '$pageSize', 'after': ?after},
    );
    final data = await read(path.toString());
    final raw = data['items'];
    if (raw is! List<Object?> ||
        raw.length > pageSize ||
        !data.containsKey('next_after')) {
      throw _invalid;
    }
    final rows = <RegisterInventoryRow>[];
    var previous = after;
    for (final row in raw) {
      if (row is! Map<String, Object?>) throw _invalid;
      final id = _uuid(row['id']);
      if (previous != null && id.compareTo(previous) <= 0) throw _invalid;
      previous = id;
      final name = row['name'];
      final active = row['active'];
      final version = row['version'];
      // Validate the complete existing response without exposing receipt
      // series or creating any financial controls in the view.
      _uuid(row['receipt_series_id']);
      if (name is! String ||
          name.trim().isEmpty ||
          name.runes.length > 120 ||
          active is! bool ||
          version is! int ||
          version < 1 ||
          version > 9007199254740991) {
        throw _invalid;
      }
      rows.add(RegisterInventoryRow(id, name, active, version));
    }
    final next = data['next_after'] == null ? null : _uuid(data['next_after']);
    if (next != null && (rows.length != pageSize || next != rows.last.id)) {
      throw _invalid;
    }
    return RegisterInventoryPage(rows, next);
  }

  static String _uuid(Object? value) {
    if (value is String &&
        _uuidPattern.hasMatch(value) &&
        value != '00000000-0000-0000-0000-000000000000') {
      return value;
    }
    throw _invalid;
  }
}
