# CORE-05 native login checkpoint

**Status IN_PROGRESS.** This checkpoint uses verified CORE-02 and CORE-03 and the FND-02 shared design system. [Device session decision](../adr/core-05-device-session.md)

## Implemented and exercised

- Native device activation, secure refresh-token storage, PIN unlock, token rotation, current-identity verification and logout. The app locks on restart, backgrounding, idle timeout and access expiry. The scoped Staff and Kitchen identities open their corresponding initial workspace.
- Linux Flutter 3.50.4 and Dart 3.14.4 passed `dart format --output=none --set-exit-if-changed lib test`, `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub` and all 21 `flutter test --no-pub` cases. The auth cases exercised loopback TLS, response timeouts, refresh and logout across restart, monotonic access expiry, cooldown, the Keychain/Keystore plugin's test adapter and the Lao Kitchen widget.
- A separate test connected the Flutter client to the actual Rust API via a disposable HTTPS Caddy proxy and PostgreSQL 17.12. It verified one-time activation, failed and successful PIN checks after refresh, unchanged device identity and server revocation from the locked screen. The test used a memory credential store.
- Lao activation and Kitchen screenshots were captured at 390 × 844 by the Flutter test renderer with synthetic identity data.

The review found a stale credential could survive an indeterminate refresh or an interrupted sign-out, and PIN verification time could extend access display. The regression tests cover these cases. Previously saved development credentials with no vault revision require a new activation code.

## Open acceptance criteria

- Run signed Android and iOS builds on supported devices to verify Keystore and Keychain persistence, lock and credential restore behavior.
- Finish Owner passkey sign-in and authorized workspace/store selection.
- Verify the device-bound offline grant and local protections before enabling offline unlock. The current mobile checkpoint requires an online PIN check.

The Cloud Linux workspace has no Android SDK or connected mobile device. The hosted build pipeline and physical-device checks cover their respective environments.
