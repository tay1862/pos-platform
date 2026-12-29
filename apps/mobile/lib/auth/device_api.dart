import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum DeviceRole { staff, kitchen }

enum DeviceAuthIssue {
  rejected,
  rateLimited,
  connectionUnavailable,
  storageUnavailable,
  unavailable,
  malformedResponse,
  activationRequired,
  sessionExpired,
  signOutUnconfirmed,
}

final class DeviceAuthFailure implements Exception {
  const DeviceAuthFailure(this.issue, {this.retryAfter});

  final DeviceAuthIssue issue;
  final Duration? retryAfter;
}

final class DeviceIdentity {
  const DeviceIdentity({
    required this.tenantId,
    required this.storeId,
    required this.userId,
    required this.membershipId,
    required this.deviceId,
    required this.role,
    required this.permissionEpoch,
  });

  factory DeviceIdentity.fromJson(Map<String, Object?> value) {
    final epoch = value['permission_epoch'];
    if (epoch is! int || epoch < 1 || epoch > 9007199254740991) {
      throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
    }
    final role = switch (value['role']) {
      'STAFF' => DeviceRole.staff,
      'KITCHEN' => DeviceRole.kitchen,
      _ => throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse),
    };
    return DeviceIdentity(
      tenantId: _id(value['tenant_id']),
      storeId: _id(value['store_id']),
      userId: _id(value['user_id']),
      membershipId: _id(value['membership_id']),
      deviceId: _id(value['device_id']),
      role: role,
      permissionEpoch: epoch,
    );
  }

  final String tenantId;
  final String storeId;
  final String userId;
  final String membershipId;
  final String deviceId;
  final DeviceRole role;
  final int permissionEpoch;

  bool matchesDevice(DeviceIdentity other) =>
      tenantId == other.tenantId &&
      storeId == other.storeId &&
      userId == other.userId &&
      membershipId == other.membershipId &&
      deviceId == other.deviceId;

  Map<String, Object?> toJson() => {
    'tenant_id': tenantId,
    'store_id': storeId,
    'user_id': userId,
    'membership_id': membershipId,
    'device_id': deviceId,
    'role': role.name.toUpperCase(),
    'permission_epoch': permissionEpoch,
  };
}

final class DeviceGrant {
  const DeviceGrant({
    required this.identity,
    required this.access,
    required this.refresh,
    required this.ttl,
  });

  factory DeviceGrant.fromJson(Map<String, Object?> value) {
    final ttl = value['expires_in'];
    if (ttl is! int || ttl < 1 || ttl > 900) {
      throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
    }
    return DeviceGrant(
      identity: DeviceIdentity.fromJson(_map(value['identity'])),
      access: readDeviceToken(value['access_token']),
      refresh: readDeviceToken(value['refresh_token']),
      ttl: Duration(seconds: ttl),
    );
  }

  final DeviceIdentity identity;
  final String access;
  final String refresh;
  final Duration ttl;
}

abstract interface class DeviceApi {
  Future<DeviceGrant> activate({
    required String code,
    required String pin,
    required String name,
    required String platform,
  });

  Future<DeviceGrant> refresh(String refresh);
  Future<void> verifyPin(String access, String pin);
  Future<DeviceIdentity> identify(String access);
  Future<void> revoke(String access);
}

final class HttpDeviceApi implements DeviceApi {
  HttpDeviceApi(
    String origin, {
    HttpClient? client,
    Duration requestTimeout = const Duration(seconds: 8),
  }) : origin = _httpsOrigin(origin),
       _client = client ?? HttpClient(),
       _timeout = requestTimeout;

  final Uri origin;
  final HttpClient _client;
  final Duration _timeout;

  @override
  Future<DeviceGrant> activate({
    required String code,
    required String pin,
    required String name,
    required String platform,
  }) async => DeviceGrant.fromJson(
    await _request(
      'POST',
      '/v1/auth/activate',
      expected: 201,
      data: {'code': code, 'pin': pin, 'name': name, 'platform': platform},
    ),
  );

  @override
  Future<DeviceGrant> refresh(String refresh) async => DeviceGrant.fromJson(
    await _request(
      'POST',
      '/v1/auth/refresh',
      data: {'refresh_token': refresh},
    ),
  );

  @override
  Future<void> verifyPin(String access, String pin) async {
    final result = await _request(
      'POST',
      '/v1/auth/pin/verify',
      access: access,
      data: {'pin': pin},
    );
    if (result['status'] != 'pin_verified') {
      throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
    }
  }

  @override
  Future<DeviceIdentity> identify(String access) async =>
      DeviceIdentity.fromJson(await _request('GET', '/v1/me', access: access));

  @override
  Future<void> revoke(String access) async {
    final result = await _request('POST', '/v1/auth/logout', access: access);
    if (result['status'] != 'revoked') {
      throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
    }
  }

  Future<Map<String, Object?>> _request(
    String method,
    String path, {
    String? access,
    int expected = 200,
    Map<String, Object?>? data,
  }) async {
    final elapsed = Stopwatch()..start();
    final opening = _client.openUrl(method, origin.resolve(path));
    final HttpClientRequest request;
    try {
      request = await opening.timeout(_timeout);
    } on TimeoutException {
      unawaited(opening.then<void>(_abort, onError: (Object _) {}));
      throw const DeviceAuthFailure(DeviceAuthIssue.connectionUnavailable);
    } on IOException {
      throw const DeviceAuthFailure(DeviceAuthIssue.connectionUnavailable);
    }

    try {
      return await _exchange(
        request,
        access,
        expected,
        data,
      ).timeout(_timeout - elapsed.elapsed);
    } on TimeoutException {
      _abort(request);
      throw const DeviceAuthFailure(DeviceAuthIssue.unavailable);
    } on IOException {
      throw const DeviceAuthFailure(DeviceAuthIssue.unavailable);
    } on FormatException {
      throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
    }
  }

  Future<Map<String, Object?>> _exchange(
    HttpClientRequest request,
    String? access,
    int expected,
    Map<String, Object?>? data,
  ) async {
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (access != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $access');
    }
    if (data != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(data));
    }
    final response = await request.close();
    if (response.statusCode != expected) {
      final failure = switch (response.statusCode) {
        400 || 401 || 403 => const DeviceAuthFailure(DeviceAuthIssue.rejected),
        429 => DeviceAuthFailure(
          DeviceAuthIssue.rateLimited,
          retryAfter: _retryAfter(response.headers),
        ),
        _ => const DeviceAuthFailure(DeviceAuthIssue.unavailable),
      };
      await response.listen((_) {}).cancel();
      throw failure;
    }

    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 65536) {
        throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
      }
      bytes.addAll(chunk);
    }
    return _map(_map(jsonDecode(utf8.decode(bytes)))['data']);
  }

  void close() => _client.close(force: true);
}

void _abort(HttpClientRequest request) {
  unawaited(request.done.then<void>((_) {}, onError: (Object _) {}));
  request.abort();
}

Duration? _retryAfter(HttpHeaders headers) {
  final raw = headers[HttpHeaders.retryAfterHeader];
  final seconds = raw?.length == 1 ? int.tryParse(raw!.single) : null;
  return seconds != null && seconds > 0 && seconds <= 86400
      ? Duration(seconds: seconds)
      : null;
}

Uri _httpsOrigin(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    throw const FormatException('Use the configured HTTPS API origin.');
  }
  return Uri.parse(uri.origin);
}

final _uuid = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
final _token = RegExp(r'^[a-zA-Z0-9_-]{43}$');

String _id(Object? value) {
  if (value is String && _uuid.hasMatch(value)) return value;
  throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
}

String readDeviceToken(Object? value) {
  if (value is String && _token.hasMatch(value)) return value;
  throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
}

Map<String, Object?> _map(Object? value) {
  if (value is Map<String, Object?>) return value;
  throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
}
