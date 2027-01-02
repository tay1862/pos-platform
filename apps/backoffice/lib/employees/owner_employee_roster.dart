import '../auth/owner_gateway.dart';

enum EmployeeRosterRole { staff, kitchen }

enum EmployeeRosterStatus { active, inactive, revoked }

final class EmployeeRosterRow {
  const EmployeeRosterRow(
    this.displayName,
    this.role,
    this.status,
    this.version,
  );

  final String displayName;
  final EmployeeRosterRole role;
  final EmployeeRosterStatus status;
  final int version;
}

final class EmployeeRosterPage {
  EmployeeRosterPage(List<EmployeeRosterRow> rows, this.next)
    : rows = List.unmodifiable(rows);

  final List<EmployeeRosterRow> rows;
  final String? next;
}

abstract interface class OwnerEmployeeRosterReader {
  Future<EmployeeRosterPage> readEmployees({String? after});
}

/// The existing Owner request is scoped on the server to the selected branch.
/// Membership IDs are used to validate pagination and kept out of the rows.
final class OwnerEmployeeRoster implements OwnerEmployeeRosterReader {
  const OwnerEmployeeRoster(this.read);

  static const pageSize = 25;
  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);
  static final _uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final Future<Map<String, Object?>> Function(String path) read;

  @override
  Future<EmployeeRosterPage> readEmployees({String? after}) async {
    if (after != null) _uuid(after);
    final path = Uri(
      path: '/v1/employees',
      queryParameters: {'limit': '$pageSize', 'after': ?after},
    );
    final data = await read(path.toString());
    final items = data['items'];
    if (items is! List<Object?> ||
        items.length > pageSize ||
        !data.containsKey('next_after')) {
      throw _invalid;
    }
    var previous = after;
    final rows = <EmployeeRosterRow>[];
    for (final item in items) {
      if (item is! Map<String, Object?>) throw _invalid;
      final id = _uuid(item['id']);
      if (previous != null && id.compareTo(previous) <= 0) throw _invalid;
      previous = id;
      final name = item['display_name'];
      final version = item['version'];
      if (name is! String ||
          name.trim().isEmpty ||
          version is! int ||
          version < 1 ||
          version > 9007199254740991) {
        throw _invalid;
      }
      final role = switch (item['role']) {
        'STAFF' => EmployeeRosterRole.staff,
        'KITCHEN' => EmployeeRosterRole.kitchen,
        _ => throw _invalid,
      };
      final status = switch (item['status']) {
        'ACTIVE' => EmployeeRosterStatus.active,
        'INACTIVE' => EmployeeRosterStatus.inactive,
        'REVOKED' => EmployeeRosterStatus.revoked,
        _ => throw _invalid,
      };
      rows.add(EmployeeRosterRow(name, role, status, version));
    }
    final next = data['next_after'] == null ? null : _uuid(data['next_after']);
    if (next != null && (rows.length != pageSize || next != previous)) {
      throw _invalid;
    }
    return EmployeeRosterPage(rows, next);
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
