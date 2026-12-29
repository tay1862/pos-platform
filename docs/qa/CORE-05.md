# CORE-05 device and Owner sign-in checkpoints

**Status REVIEW.** This work uses verified CORE-02 and CORE-03 and the FND-02 shared design system. The draft PR is stacked on verified CORE-04. [PR #12](https://github.com/tay1862/pos-platform/pull/12) · [Device session decision](../adr/core-05-device-session.md) · [Owner web decision](../adr/core-05-owner-web.md)

## Implemented and exercised

- Native device activation, secure refresh-token storage, PIN unlock, token rotation, current-identity verification and logout. The app locks on restart, backgrounding, idle timeout and access expiry. The scoped Staff and Kitchen identities open their corresponding initial workspace.
- Linux Flutter 3.50.4 and Dart 3.14.4 passed `dart format --output=none --set-exit-if-changed lib test`, `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub` and all 21 `flutter test --no-pub` cases. The auth cases exercised loopback TLS, response timeouts, refresh and logout across restart, monotonic access expiry, cooldown, the Keychain/Keystore plugin's test adapter and the Lao Kitchen widget.
- A separate test connected the Flutter client to the actual Rust API via a disposable HTTPS Caddy proxy and PostgreSQL 17.12. It verified one-time activation, failed and successful PIN checks after refresh, unchanged device identity and server revocation from the locked screen. The test used a memory credential store.
- Lao activation and Kitchen screenshots were captured at 390 × 844 by the Flutter test renderer with synthetic identity data.

The review found a stale credential could survive an indeterminate refresh or an interrupted sign-out, and PIN verification time could extend access display. The reviewer approved the corrected native checkpoint at `fa1af965d92a15b5d91e3cb82fa1808f06dfcb57`. All four hosted jobs passed on the exact source. Previously saved development credentials with no vault revision require a new activation code. [Transcript](CORE-05-validation.txt) · [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52428146827)

## Owner web evidence

- Back Office supports Owner password sign-in, setup-code enrollment, passkey assertion, branch selection and sign-out using the existing browser session API. The connected build passed `flutter analyze --no-pub`, three widget tests and a release web build with `POS_OWNER_LIVE=true`.
- Migration 023 and `GET /v1/stores` passed real PostgreSQL tests for active Owner assignments, excluded Staff and inactive branches, unauthenticated and cross-origin requests, and stable pagination. The same run passed the existing authentication and recovery regressions.
- An isolated Chromium test ran the compiled Dart gateway against a real HTTPS proxy, Rust API and PostgreSQL. It verified passkey sign-in, selection of an assigned branch, confirmed scope and cookie sign-out. The authenticator was virtual and the account was synthetic.

## Open acceptance criteria

- Run signed Android and iOS builds on supported devices to verify Keystore and Keychain persistence, lock and credential restore behavior.
- Approve and implement the native Owner session path for the single mobile app. The connected Back Office covers the browser path.
- Verify the device-bound offline grant and local protections before enabling offline unlock. The current mobile checkpoint requires an online PIN check.
- Verify a real platform passkey and email relay on the approved HTTPS origin. Full onboarding and management UI belong to their designated Blueprint tasks.

The Cloud Linux workspace has no Android SDK or connected mobile device. The hosted build pipeline and physical-device checks cover their respective environments.
