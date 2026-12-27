# FND-02 · Shared Flutter design system and gallery

**Status** REVIEW. Independent review and owner acceptance are pending.

**Branch** `foundation/fnd-02`. The implementation is `4de3d0bab3711eac4c250fc00c3bfb56bad272bd`. The preceding commit `3f3d9804336e44b6e3a710fbeec70658a93b2133` is the rendered and tested Dart code. The final implementation commit adds only the OFL notice asset declarations. The handoff commit adds this evidence record.

**Dependency** FND-01 is VERIFIED at `dbd93fb7cf47cc5a460a3e7f4442247272935857`. The isolated branch started clean at that exact commit. The accepted run covered Rust/PostgreSQL, Android/web, iOS simulator, and security. [FND-01 acceptance](FND-01.md), [accepted Foundation CI run](https://github.com/tay1862/pos-platform/actions/runs/52041148901).

**Traceability** Blueprint §§3–4, ADR-01/02/03/04/14, and gallery-level evidence for R-01, R-04, R-05, R-07–R-13 and UX-01–UX-03. Domain, API, physical hardware, usability and performance tests have their own tasks.

## Implementation

- `packages/design_system/lib` holds the theme and design tokens, shared components, role and responsive navigation, and synthetic previews. Sales supports menu search, filters, grid/list, modifiers, an in-memory cart, and named ticket picking. Kitchen sample jobs move between waiting, preparing and ready. Owner and Back Office include the sample dashboard, catalog search/filter/sort/selection/pagination, and operations cues.
- `packages/localization` supplies Lao-first copy and locale-aware LAK formatting, with English and Thai. The shared package carries Inter, Noto Sans Lao, Noto Sans Thai, their OFL notices, and six photograph credits and licenses in [the asset notice](../../packages/design_system/assets/menu/README.txt). The Lucide dependency is pinned in all relevant lockfiles.
- `apps/mobile` and `apps/backoffice` load the actual gallery in their normal Flutter entry points. The gallery settings expose role, language, theme, reduced motion, loading, empty, error, stale and permission-denied previews.
- `packages/design_system/test` contains interaction, theme, accessibility and golden checks. Both app test directories have an entry-point smoke test. `.github/workflows/foundation.yml` includes the shared package in the existing Flutter checks and bundles the web renderer in the release output. `docs/engineering/development.md` documents the corresponding local commands.

The sample registry includes lightweight presentations for later product screens. In particular, authentication, activation, import and some administration or financial screens have preview notices, sample fields or generic selection/confirmation cards. They do not constitute full product flows. State changes are in memory and explicitly use synthetic records. This commit changes neither contracts nor migrations.

For the exact file list, run `git diff --name-status dbd93fb7cf47cc5a460a3e7f4442247272935857..4de3d0bab3711eac4c250fc00c3bfb56bad272bd`. The local evidence directory includes this list and the final handoff changes.

## Verification

In the command table, `$evidence` is the absolute path to the sibling `fnd02-evidence` directory. Used the official Linux Flutter 3.50.4 distribution, framework `fd84ba6db8` and its bundled Dart 3.14.4. The downloaded archive passed the checksum in the official release manifest.

| Command | Result and evidence |
|---|---|
| `dart format --output=none --set-exit-if-changed packages/localization/lib` | Passed. |
| In `packages/design_system`, `apps/mobile` and `apps/backoffice`: `flutter --suppress-analytics pub get --enforce-lockfile --offline`, `dart format --output=none --set-exit-if-changed lib test`, `flutter --suppress-analytics analyze --no-pub`, `flutter --suppress-analytics test --no-pub --reporter expanded` | Passed. Three analyzer runs reported no issues. All 11 shared tests and both one-test app suites passed. See `final-static-and-app-checks.txt` and `shared-tests-final.txt`. Design system tests cover Lao default plus Thai and English, cart state retention, desktop catalog controls, keyboard focus, labeled and 48 dp touch targets, 200% text at 320 dp and 1024 dp, a non-financial Kitchen flow, three Lao raster goldens, payment-preview guards, and WCAG AA color pairs in all ten brand and brightness combinations. Each app has one smoke test. |
| `flutter --suppress-analytics test --no-pub --update-goldens --reporter expanded` in `packages/design_system` | Passed, 11 tests. The three baselines use the actual Flutter widget renderer, loaded fonts and product images. |
| `flutter --suppress-analytics build bundle --release --no-pub` in `apps/mobile` | Passed. The final run also used `--asset-dir "$evidence/mobile-flutter-assets"` and verified all three packaged OFL notices. See `mobile-license-assets-verified.txt`. This command is distinct from APK packaging. |
| `flutter --suppress-analytics build web --release --no-pub --no-web-resources-cdn --output "$evidence/backoffice-web-final"` in `apps/backoffice` | Passed. The locally served release passed Chromium checks at 1440 × 900 and 390 × 844. All three packaged OFL notices were present. See `web-build-final-licensed.txt` and `web-render-verified.txt`. |
| `flutter build apk --release --no-pub` in `apps/mobile` | APK unverified. The first two attempts failed with a network error fetching the pinned Gradle distribution. The distribution then passed its pinned SHA-256 check and was seeded locally. A diagnostic `timeout 150 gradle --no-daemon --info :app:assembleRelease` reached Gradle plugin resolution but timed out with exit 124. Automatic review declined to continue a separate cached APK attempt because the subprocess triggered an external Google Analytics request with an unverified payload. There is no APK in the expected output directory. |
| `flutter build ios --simulator --debug --no-codesign --no-pub` | Unrun. This Linux computer has no Xcode/iOS simulator. FND-01’s iOS simulator run covers the base commit only. |

### Rendered evidence

- [Lao mobile Sales, 390 × 844 Flutter golden](../../packages/design_system/test/goldens/sell-lo-phone.png)
- [Lao desktop Back Office, 1440 × 900 Flutter golden](../../packages/design_system/test/goldens/backoffice-lo-desktop.png)
- [Lao desktop catalog, 1440 × 900 Flutter golden](../../packages/design_system/test/goldens/catalog-lo-desktop.png)

Chromium 151.0.7922.34 ran `python3 ../fnd02-evidence/render-web.py ../fnd02-evidence/backoffice-web-final` against the compiled Back Office release on a loopback server. It navigated through the Lao overview and catalog at both widths and captured four screenshots. The harness rejects requests outside the local gallery origin. The corrected run observed no external requests or uncaught page errors.

Raw logs, including earlier unsuccessful attempts, are kept in the sibling `fnd02-evidence` directory on the selected computer. The initial runs exposed pre-extraction Material localization delegates, missing icon fonts in the first goldens, a 200% text-scale cart overflow, and missing Lao glyphs in inherited catalog headers. The last finding came from reading the Chromium render and led to the bundled font being applied to inherited styles. Automatic review cut off an earlier combined validation when it detected an external analytics request. The final CLI checks explicitly suppressed analytics.

### Pending acceptance

Physical Android/iPhone, VoiceOver, TalkBack and printer behavior require external device review. Native-language approval of the Lao wording remains an owner review item. This task does not assert UX-04 profiling, UX-05 usability, FND-04 printer compatibility, or end-to-end business verification. No GitHub Actions, publication, or deployment was started for this branch.
