import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'device_api.dart';

final class DeviceCredential {
  const DeviceCredential(this.identity, this.refresh);

  final DeviceIdentity identity;
  final String refresh;
}

abstract interface class DeviceCredentialStore {
  Future<DeviceCredential?> read();
  Future<void> save(DeviceCredential credential);
  Future<void> clear();
}

/// A single OS-protected record keeps scope and refresh rotation together.
final class SecureDeviceCredentials implements DeviceCredentialStore {
  SecureDeviceCredentials(Uri origin, {FlutterSecureStorage? storage})
    : _key = 'pos.device.session.v1.${origin.origin}',
      _storage = storage ?? _platformStorage;

  static const _platformStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      storageNamespace: 'pos_device_credentials',
      resetOnError: false,
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
      synchronizable: false,
    ),
  );

  final String _key;
  final FlutterSecureStorage _storage;

  @override
  Future<DeviceCredential?> read() async {
    final record = await _storage.read(key: _key);
    if (record == null) return null;
    try {
      final data = jsonDecode(record);
      if (data is Map<String, Object?>) {
        final identity = data['identity'];
        if (identity is Map<String, Object?>) {
          return DeviceCredential(
            DeviceIdentity.fromJson(identity),
            readDeviceToken(data['refresh_token']),
          );
        }
      }
    } on FormatException {
      throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
    }
    throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
  }

  @override
  Future<void> save(DeviceCredential credential) => _storage.write(
    key: _key,
    value: jsonEncode({
      'identity': credential.identity.toJson(),
      'refresh_token': credential.refresh,
    }),
  );

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
