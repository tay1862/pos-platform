# CORE-05 native login checkpoint

**Status IN_PROGRESS.** This checkpoint uses verified CORE-02 and CORE-03 and the FND-02 shared design system. [Device session decision](../adr/core-05-device-session.md)

## Implemented and exercised

- Native device activation, secure refresh-token storage, PIN unlock, token rotation, current-identity verification and logout. The app locks on restart, backgrounding, idle timeout and access expiry. The scoped Staff and Kitchen identities open their corresponding initial workspace.
- Linux Flutter 3.50.4 and Dart 3.14.4 passed `dart format --output=none --set-exit-if-changed lib test`, `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub` and all 13 `flutter test --no-pub` cases. Eight auth cases exercised real loopback TLS with scripted replies, state transitions with test credentials, retry cooldown, the Keychain/Keystore plugin's test adapter, and the Lao Kitchen widget. The five existing mobile tests also passed.
- Lao activation and Kitchen screenshots were captured at 390 × 844 by the Flutter test renderer with synthetic identity data.

## Open acceptance criteria

- Run signed Android and iOS builds on supported devices to verify Keystore and Keychain persistence, lock and credential restore behavior.
- Finish Owner passkey sign-in and authorized workspace/store selection.
- Verify the device-bound offline grant and local protections before enabling offline unlock. The current mobile checkpoint requires an online PIN check.

The Cloud Linux workspace has no Android SDK or connected mobile device. The hosted build pipeline and physical-device checks cover their respective environments.
