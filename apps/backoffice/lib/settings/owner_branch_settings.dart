import '../auth/owner_gateway.dart';

enum StoreTheme { system, light, dark }

final class BranchProfile {
  const BranchProfile({
    required this.name,
    required this.currency,
    required this.timezone,
    required this.dayCutoff,
    required this.version,
    required this.businessTimeVersion,
  });

  final String name, currency, timezone, dayCutoff;
  final int version, businessTimeVersion;
}

final class BranchSettings {
  BranchSettings({
    required this.version,
    required this.theme,
    required List<int> operatingDays,
  }) : operatingDays = List.unmodifiable(operatingDays);

  final int version;
  final StoreTheme theme;
  final List<int> operatingDays;
}

abstract interface class OwnerBranchSettingsReader {
  Future<BranchProfile> readBranchProfile(StoreRef store);
  Future<BranchSettings> readBranchSettings(StoreRef store);
}

/// Read-only projection of existing selected-branch endpoints. The server
/// remains authoritative; these separate requests are not an atomic snapshot.
final class OwnerBranchSettings implements OwnerBranchSettingsReader {
  const OwnerBranchSettings(this.read);

  final Future<Map<String, Object?>> Function(String path) read;

  static const _invalid = OwnerAuthFailure(OwnerAuthIssue.unavailable);

  @override
  Future<BranchProfile> readBranchProfile(StoreRef store) async {
    final data = await read(
      Uri(pathSegments: ['', 'v1', 'stores', store.storeId]).toString(),
    );
    if (data['id'] != store.storeId || data['currency'] != 'LAK') {
      throw _invalid;
    }
    final cutoff = _text(data['day_cutoff']);
    if (!RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$')
        .hasMatch(cutoff)) {
      throw _invalid;
    }
    return BranchProfile(
      name: _text(data['name']),
      currency: 'LAK',
      timezone: _text(data['timezone']),
      dayCutoff: cutoff,
      version: _version(data['version'], minimum: 1),
      businessTimeVersion: _version(data['business_time_version'], minimum: 1),
    );
  }

  @override
  Future<BranchSettings> readBranchSettings(StoreRef store) async {
    final data = await read('/v1/settings');
    if (data['store_id'] != store.storeId) throw _invalid;
    final theme = switch (data['theme']) {
      'SYSTEM' => StoreTheme.system,
      'LIGHT' => StoreTheme.light,
      'DARK' => StoreTheme.dark,
      _ => throw _invalid,
    };
    final rawDays = data['operating_days'];
    if (rawDays is! List<Object?> || rawDays.isEmpty || rawDays.length > 7) {
      throw _invalid;
    }
    final days = <int>{};
    for (final day in rawDays) {
      if (day is! int || day < 1 || day > 7 || !days.add(day)) throw _invalid;
    }
    final version = _version(data['version'], minimum: 0);
    // Version zero can only represent the absent legacy row with defaults.
    if (version == 0 && (theme != StoreTheme.system || days.length != 7)) {
      throw _invalid;
    }
    return BranchSettings(
      version: version,
      theme: theme,
      operatingDays: days.toList()..sort(),
    );
  }

  static String _text(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    throw _invalid;
  }

  static int _version(Object? value, {required int minimum}) {
    if (value is int && value >= minimum && value <= 9007199254740991) {
      return value;
    }
    throw _invalid;
  }
}
