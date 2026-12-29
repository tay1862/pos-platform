import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'device_api.dart';

final class DeviceCredential {
  const DeviceCredential(this.identity, this.refresh);

  final DeviceIdentity identity;
  final String? refresh;
}

abstract interface class DeviceCredentialStore {
  Future<DeviceCredential?> read();
  Future<void> save(DeviceCredential credential);
  Future<void> clear();
}

/// The vault holds credentials and a flushed file identifies its current save.
final class SecureDeviceCredentials implements DeviceCredentialStore {
  SecureDeviceCredentials(
    Uri origin, {
    FlutterSecureStorage? storage,
    Future<File> Function()? revisionFile,
  }) : _key = 'pos.device.session.v1.${origin.origin}',
       _storage = storage ?? _platformStorage,
       _revisionFile = revisionFile ?? _appRevisionFile;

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
  final Future<File> Function() _revisionFile;
  static final _random = Random.secure();

  static Future<File> _appRevisionFile() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return File('${directory.path}/pos_device_session_revision');
  }

  @override
  Future<DeviceCredential?> read() async {
    final record = await _storage.read(key: _key);
    if (record == null) return null;
    try {
      final data = jsonDecode(record);
      if (data is Map<String, Object?>) {
        final identity = data['identity'];
        if (identity is Map<String, Object?>) {
          final saved = DeviceIdentity.fromJson(identity);
          final revision = data['revision'];
          final file = await _revisionFile();
          if (revision is! String ||
              !await file.exists() ||
              await file.readAsString() != revision) {
            return DeviceCredential(saved, null);
          }
          final refresh = data['refresh_token'];
          return DeviceCredential(
            saved,
            refresh == null ? null : readDeviceToken(refresh),
          );
        }
      }
    } on FormatException {
      throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
    }
    throw const DeviceAuthFailure(DeviceAuthIssue.malformedResponse);
  }

  @override
  Future<void> save(DeviceCredential credential) async {
    final revision = await _advanceRevision();
    await _storage.write(
      key: _key,
      value: jsonEncode({
        'identity': credential.identity.toJson(),
        'refresh_token': credential.refresh,
        'revision': revision,
      }),
    );
  }

  @override
  Future<void> clear() async {
    await _advanceRevision();
    await _storage.delete(key: _key);
  }

  Future<String> _advanceRevision() async {
    final revision = base64Url.encode(
      List<int>.generate(18, (_) => _random.nextInt(256)),
    );
    // Android's encrypted preference write can finish asynchronously. Flush
    // the new revision before the vault write so a restored old record is stale.
    await (await _revisionFile()).writeAsString(revision, flush: true);
    return revision;
  }
}
