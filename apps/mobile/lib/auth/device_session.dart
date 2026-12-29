import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device_api.dart';
import 'device_credentials.dart';

enum DeviceSessionStep { restoring, activation, locked, workspace }

typedef _TimedGrant = ({DeviceGrant grant, Duration deadline});

final class DeviceSession extends ChangeNotifier {
  DeviceSession(
    this._api,
    this._credentials, {
    Duration Function()? monotonicNow,
  }) : _now = monotonicNow ?? _startClock();

  final DeviceApi _api;
  final DeviceCredentialStore _credentials;
  final Duration Function() _now;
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
      _step = _stored?.refresh == null
          ? DeviceSessionStep.activation
          : DeviceSessionStep.locked;
      if (_stored != null && _stored!.refresh == null) {
        _failure = const DeviceAuthFailure(DeviceAuthIssue.activationRequired);
      }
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
      final started = _now();
      final grant = await _api.activate(
        code: code,
        pin: pin,
        name: name,
        platform: platform,
      );
      await _persist(DeviceCredential(grant.identity, grant.refresh));
      _step = DeviceSessionStep.locked;
      _openWorkspace((grant: grant, deadline: started + grant.ttl), generation);
    });
  }

  Future<void> unlock(String pin) async {
    if (_step != DeviceSessionStep.locked ||
        _stored?.refresh == null ||
        waitingToRetry) {
      return;
    }
    final generation = _lockGeneration;
    await _run(() async {
      final timed = await _rotate();
      if (_disposed || generation != _lockGeneration) return;
      final grant = timed.grant;
      _remaining(timed.deadline);
      await _api.verifyPin(grant.access, pin);
      if (_disposed || generation != _lockGeneration) return;
      _remaining(timed.deadline);
      final current = await _api.identify(grant.access);
      if (!grant.identity.matchesDevice(current) ||
          grant.identity.role != current.role ||
          grant.identity.permissionEpoch != current.permissionEpoch) {
        throw const DeviceAuthFailure(DeviceAuthIssue.rejected);
      }
      _openWorkspace(timed, generation);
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
    final previous = _stored;
    if (_busy || previous == null) return;
    final access = _active?.access;
    lock();
    await _run(() async {
      await _forget();
      _emit();
      try {
        if (access != null) {
          await _api.revoke(access);
        } else if (previous.refresh case final refresh?) {
          final grant = await _api.refresh(refresh);
          if (!previous.identity.matchesDevice(grant.identity)) {
            throw const DeviceAuthFailure(DeviceAuthIssue.rejected);
          }
          await _api.revoke(grant.access);
        } else {
          throw const DeviceAuthFailure(DeviceAuthIssue.rejected);
        }
      } on DeviceAuthFailure {
        throw const DeviceAuthFailure(DeviceAuthIssue.signOutUnconfirmed);
      }
    });
  }

  Future<_TimedGrant> _rotate() async {
    final previous = _stored!;
    final refresh = previous.refresh;
    if (refresh == null) {
      throw const DeviceAuthFailure(DeviceAuthIssue.activationRequired);
    }

    // Keep an on-disk recovery state before a request can use the single-use
    // token. A restart can only unlock with a subsequently committed record.
    await _persist(DeviceCredential(previous.identity, null));
    _step = DeviceSessionStep.activation;
    final started = _now();
    final DeviceGrant next;
    try {
      next = await _api.refresh(refresh);
    } on DeviceAuthFailure catch (error) {
      switch (error.issue) {
        case DeviceAuthIssue.connectionUnavailable ||
            DeviceAuthIssue.rateLimited:
          await _persist(previous);
          _step = DeviceSessionStep.locked;
          rethrow;
        case DeviceAuthIssue.rejected:
          await _forget();
          rethrow;
        default:
          throw const DeviceAuthFailure(DeviceAuthIssue.activationRequired);
      }
    }
    if (!previous.identity.matchesDevice(next.identity)) {
      await _forget();
      throw const DeviceAuthFailure(DeviceAuthIssue.rejected);
    }
    await _persist(DeviceCredential(next.identity, next.refresh));
    _step = DeviceSessionStep.locked;
    return (grant: next, deadline: started + next.ttl);
  }

  Future<void> _persist(DeviceCredential credential) async {
    await _credentials.save(credential);
    _stored = credential;
  }

  Future<void> _forget() async {
    await _credentials.clear();
    _stored = null;
    _step = DeviceSessionStep.activation;
  }

  void _openWorkspace(_TimedGrant timed, int generation) {
    if (_disposed) return;
    if (generation != _lockGeneration) {
      return;
    }
    final remaining = _remaining(timed.deadline);
    _active = timed.grant;
    _step = DeviceSessionStep.workspace;
    _expiry?.cancel();
    _expiry = Timer(remaining, lock);
    recordActivity();
  }

  Duration _remaining(Duration deadline) {
    final remaining = deadline - _now();
    if (remaining <= Duration.zero) {
      throw const DeviceAuthFailure(DeviceAuthIssue.sessionExpired);
    }
    return remaining;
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
      _failure = _storageFailure();
    } on MissingPluginException {
      _failure = _storageFailure();
    } on FileSystemException {
      _failure = _storageFailure();
    } finally {
      _busy = false;
      _emit();
    }
  }

  DeviceAuthFailure _storageFailure() => DeviceAuthFailure(
    _stored != null && _stored!.refresh == null
        ? DeviceAuthIssue.activationRequired
        : DeviceAuthIssue.storageUnavailable,
  );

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

Duration Function() _startClock() {
  final clock = Stopwatch()..start();
  return () => clock.elapsed;
}
