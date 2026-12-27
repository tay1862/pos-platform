# Development and validation

Run these commands from the repository root unless a block changes directory. Use the [local database runbook](../runbooks/local-development.md) for interactive PostgreSQL and API development.

## Toolchain pins

| Component | Foundation selection |
|---|---|
| Flutter and Dart | Flutter stable `3.50.4` (revision `fd84ba6db8`) with bundled Dart `3.14.4`, pinned in `.flutter-version` and both app manifests. Commit each app’s `pubspec.lock`. |
| Material UI | Flutter’s maintained `material_ui` `1.14.0`, compatible with this Flutter pin. Shared app design and localization begin in FND-02. |
| Rust | `1.101.0`, with rustfmt and Clippy via [rust-toolchain.toml](../../rust-toolchain.toml). Commit [Cargo.lock](../../server/Cargo.lock). |
| Rust framework | Axum `0.8.9`, Tokio `1.55.0`, SQLx `0.9.1`, pinned in the workspace manifest. |
| PostgreSQL | PostgreSQL `17.12` on the official Alpine 3.23 image, pinned by version and manifest digest in [development.yaml](../../deploy/compose/development.yaml). |
| Docker | Docker Engine with the Compose v2 plugin. The validation record identifies the exact versions used. |
| Android | JDK 21, Android SDK Platform 36 with Build Tools 36.1.0 and NDK `28.2.13676358`, Gradle `9.5.0` pinned by version and checksum, Android Gradle Plugin `9.3.1` from the Flutter template. CI pins Temurin `21.0.13.1+2`. |
| iOS | CI uses macOS 15 with Xcode 26.3 for its unsigned simulator build. Signed builds, TestFlight and physical device checks are separate gates. |
| Contract checks | Python `3.12.14` in CI with hash-locked OpenAPI 3.1 and JSON Schema tooling. |
| Security checks | Gitleaks `8.30.1` and OSV-Scanner `2.8.1`, pinned by SHA-256 in the workflow. |

Install Flutter from its stable release archive for your platform and verify `flutter --version`. Put Flutter’s `bin` on PATH. Install Rust through rustup and run the workspace commands from the checkout so it picks up the pinned toolchain. A C toolchain is needed to compile Rust dependencies. For Android, set `ANDROID_HOME` to the SDK, install the platform, build tools and NDK above using the Android SDK manager, and accept the SDK licenses. `flutter doctor -v` reports local platform availability. Verify Xcode separately on macOS.

Android and iOS bundle identifiers are generated development values under `com.kanghanvalley`. The Android release-mode build uses the standard debug keystore for synthetic test artifacts. Release signing and distribution require separate credentials and approval.

## Rust, contracts and PostgreSQL

```sh
(
  cd server
  cargo fmt --all -- --check
  cargo clippy --workspace --all-targets --locked -- -D warnings
  cargo test --workspace --locked
  cargo build --workspace --locked
)
python3.12 -m venv .venv
. .venv/bin/activate
python -m pip install --require-hashes -r tests/integration/requirements.txt
python tests/integration/foundation.py contracts
python tests/integration/foundation.py postgres
```

The PostgreSQL test requires a working Docker daemon. It creates a uniquely named Compose project with a disposable volume and loopback ports. It checks the local login and PostgreSQL version, runs the API, stops and restarts PostgreSQL to check readiness recovery, and removes only its own test resources. It validates live response payloads against the OpenAPI response schemas. The local DB bootstrap provisions a probe login. Product schema migrations, upgrade tests, composite keys and RLS are owned by CORE-01.

## Flutter

```sh
for app in packages/design_system apps/mobile apps/backoffice; do
  (
    cd "$app"
    flutter pub get --enforce-lockfile
    dart format --output=none --set-exit-if-changed lib test
    flutter analyze --no-pub
    flutter test --no-pub
  )
done
(cd apps/mobile && flutter build apk --release --no-pub)
(cd apps/backoffice && flutter build web --release --no-pub --no-web-resources-cdn)
```

On macOS, select the pinned Xcode and run the simulator build from the repository root.

```sh
cd apps/mobile
flutter pub get --enforce-lockfile
flutter build ios --simulator --debug --no-codesign --no-pub
```

The Android APK is written to `apps/mobile/build/app/outputs/flutter-apk/app-release.apk` and the Back Office web build to `apps/backoffice/build/web/`. The widget tests verify bootstrap rendering. FND-02 adds the design system, gallery and Lao localization evidence. Device hardware, app speed and full E2E coverage have separate task criteria.

## CI and review

[Foundation CI](../../.github/workflows/foundation.yml) runs on pull requests and can be triggered manually in GitHub. Its jobs cover local-equivalent Rust and PostgreSQL checks, contract validation, Flutter tests, Android and web builds, the unsigned iOS simulator compile, and lockfile and Git-history scans. The Android and web outputs are test artifacts. Run the [Foundation evidence checklist](../qa/FND-01.md) against the change and record real results in the task report. Blueprint §15 defines the later migration, compatibility, permission, security, performance, physical testing and release gates.

### Gallery compact density

FND-02 adopts the owner-approved compact visual density. Shared `PosCompact` tokens control typography, spacing, icon glyphs, strokes and card/table sizing. Standard phone Sales shows a three-column, four-row grid of 12 equal synthetic product tiles at 390 × 844. Narrow or enlarged-text layouts reflow and scroll. Desktop catalog rows have a 48–52 dp height, show station routing, and switch to a readable list at larger text sizes. Actionable targets stay at least 48 dp. OS text scaling stays enabled.

The fixture uses illustrative variants and is not the confirmed restaurant menu. **Photo credits** on Sales lists the source, license, crop and reuse information. Run Flutter with `--suppress-analytics` and disable analytics in the SDK configuration before unattended builds or tests. The Foundation workflow enforces this for package checks, Android and iOS build commands.
