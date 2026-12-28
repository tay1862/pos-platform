import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device_api.dart';
import 'device_credentials.dart';

enum DeviceSessionStep { restoring, activation, locked, workspace }

final class DeviceSession extends ChangeNotifier {
  DeviceSession(this._api, this._credentials);

  final DeviceApi _api;
  final DeviceCredentialStore _credentials;
  DeviceCredential? _stored;
  DeviceGrant? _active;
  DeviceSessionStep _step = DeviceSessionStep.restoring;
  DeviceAuthFailure? _failure;
  Timer? _idle;
  Timer? _expiry;
  Timer? _retry;
  bool _busy = false;
  bool _disposed = false;
  int _lockGeneration = 0;

  DeviceSessionStep get step => _step;
  DeviceAuthFailure? get failure => _failure;
  bool get busy => _busy;
  bool get waitingToRetry => _retry?.isActive ?? false;
  DeviceIdentity? get identity => _active?.identity;

  Future<void> restore() async {
    if (_step != DeviceSessionStep.restoring) return;
    await _run(() async {
      _stored = await _credentials.read();
      _step = _stored == null
          ? DeviceSessionStep.activation
          : DeviceSessionStep.locked;
    });
  }

  Future<void> activate({
    required String code,
    required String pin,
    required String name,
    required String platform,
  }) async {
    if (_step != DeviceSessionStep.activation || waitingToRetry) return;
    final generation = _lockGeneration;
    await _run(() async {
      final grant = await _api.activate(
        code: code,
        pin: pin,
        name: name,
        platform: platform,
      );
      await _save(grant);
      _openWorkspace(grant, generation);
    });
  }

  Future<void> unlock(String pin) async {
    if (_step != DeviceSessionStep.locked ||
        _stored == null ||
        waitingToRetry) {
      return;
    }
    final generation = _lockGeneration;
    await _run(() async {
      final grant = await _rotate();
      await _api.verifyPin(grant.access, pin);
      final current = await _api.identify(grant.access);
      if (!grant.identity.matchesDevice(current) ||
          grant.identity.role != current.role ||
          grant.identity.permissionEpoch != current.permissionEpoch) {
        throw const DeviceAuthFailure(DeviceAuthIssue.rejected);
      }
      _openWorkspace(grant, generation);
    });
  }

  void recordActivity() {
    if (_step != DeviceSessionStep.workspace) return;
    _idle?.cancel();
    _idle = Timer(const Duration(minutes: 5), lock);
  }

  void lock() {
    _lockGeneration++;
    _active = null;
    _idle?.cancel();
    _expiry?.cancel();
    if (_step == DeviceSessionStep.workspace) {
      _step = DeviceSessionStep.locked;
      _emit();
    }
  }

  Future<void> signOut() async {
    if (_busy || _stored == null) return;
    final previous = _active;
    lock();
    await _run(() async {
      try {
        final grant = previous ?? await _rotate();
        await _api.revoke(grant.access);
      } finally {
        await _forget();
      }
    });
  }

  Future<DeviceGrant> _rotate() async {
    final previous = _stored!;
    final DeviceGrant next;
    try {
      next = await _api.refresh(previous.refresh);
    } on DeviceAuthFailure catch (error) {
      if (error.issue == DeviceAuthIssue.rejected) await _forget();
      rethrow;
    }
    if (!previous.identity.matchesDevice(next.identity)) {
      await _forget();
      throw const DeviceAuthFailure(DeviceAuthIssue.rejected);
    }
    await _save(next);
    return next;
  }

  Future<void> _save(DeviceGrant grant) async {
    final credential = DeviceCredential(grant.identity, grant.refresh);
    await _credentials.save(credential);
    _stored = credential;
  }

  Future<void> _forget() async {
    await _credentials.clear();
    _stored = null;
    _step = DeviceSessionStep.activation;
  }

  void _openWorkspace(DeviceGrant grant, int generation) {
    if (_disposed) return;
    if (generation != _lockGeneration) {
      _step = DeviceSessionStep.locked;
      return;
    }
    _active = grant;
    _step = DeviceSessionStep.workspace;
    _expiry?.cancel();
    _expiry = Timer(grant.ttl, lock);
    recordActivity();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || _disposed) return;
    _busy = true;
    _failure = null;
    _emit();
    try {
      await operation();
    } on DeviceAuthFailure catch (error) {
      _failure = error;
      if (error.retryAfter case final delay?) {
        _retry?.cancel();
        if (!_disposed) _retry = Timer(delay, _emit);
      }
    } on PlatformException {
      _failure = const DeviceAuthFailure(DeviceAuthIssue.storageUnavailable);
    } on MissingPluginException {
      _failure = const DeviceAuthFailure(DeviceAuthIssue.storageUnavailable);
    } finally {
      _busy = false;
      _emit();
    }
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _active = null;
    _idle?.cancel();
    _expiry?.cancel();
    _retry?.cancel();
    super.dispose();
  }
}
