# FND-03 physical release/profile validation (not run)

Only synthetic data and test/debug-signing. Do not replace Loyverse, receive money, route to a live kitchen, connect a real staff account, or treat this as production. Wait for reviewed locked CI and approved shop device before beginning. This probe records Flutter event-to-framework-post-frame elapsed wall time, a useful runtime signal but not instrumented physical display scan-out. The Cloud SQLite p95 figures in [FND-03](FND-03.md) are **not** these timings.

## Reproducible APK/test build

In the accepted candidate checkout with pinned Flutter, generate one signed test APK (the existing Android test signing is not production signing). Use a valid approved release test signer consistently for repeated installation; do not remove existing real applications or datasets if signatures mismatch. Example from `apps/mobile`:

```sh
flutter --suppress-analytics pub get --enforce-lockfile
SHA="$(git rev-parse HEAD)"
flutter --suppress-analytics build apk --release --no-pub \
  --dart-define=POS_FND03_BENCHMARK=true \
  --dart-define=POS_FIXTURE_COUNT=157 \
  --dart-define=POS_BUILD_SHA="$SHA"
```

For a separate automated synthetic run, add `--dart-define=POS_FND03_AUTOMATED=true`
to the same command. In Sales, open **FND-03 QA timings**, choose the fixture
size, then select **Run 120 automated searches**. The report identifies its build,
fixture, completed count, percentiles and raw samples. Stopping, hiding Sales or
leaving the active app ends the sequence and marks a partial run incomplete.
The automated metric is programmatic query to Flutter framework frame. Use the
physical procedure below for input-to-display timing and draft recovery.

This unified diagnostic APK starts with 157 synthetic products. In its timing sheet, select 5,000 products (or return to 157); fixture replacement resets timing samples and search, preserves the acknowledged draft, and retains the choice across restart. Wait for the fixture change acknowledgment before measuring. Retain this APK's SHA-256 digest and signing certificate, together with the device compatibility details. Do not install a differently signed variant. Unlike the earlier separate QA Runner APK, this candidate keeps the normal Android application ID (`com.kanghanvalley.pos_mobile`); matching signatures can replace an existing installation. Use an approved test-only device with no existing installation of this package; do not install over an existing POS or remove its data. The exact unified candidate's full CI and signature need to pass before device distribution. For iOS a real compatible signed device installation requires the owner's authorized signing/provisioning; simulator builds are not physical proof.

## On the actual phone

1. Record exact model, OS, app build SHA and fixture count. First open seeds the entirely synthetic fixture; exclude this from warm opening measurements. Reopen the same build with its existing cache. Do not clear storage or uninstall when testing durability.
2. In Staff Sales, tap available product cards and perform repeated rapid additions; test modifier selection too. Confirm visible pending feedback and inspect cart totals. The optional timer button displays actual event-to-post-frame tap feedback; target p95 <=100 ms.
3. Run a reproducible sequence of at least 100 search inputs (Lao, Thai, English, SKU, blank, no results), including 157 and 5000-item fixtures. Record actual sample count and p50/p95/p99; do not count stale results. Target latest input-to-frame p95 <=100 ms.
4. Record warm cached view startup samples (foreground navigation/open of already cached catalog, excluding fixture seed and OS cold startup) with external integration profiling and optional warm-cache open diagnostic. Target p95 <=1 second. Diagnostic's cached-open scope starts inside Sales view initialization, not before a tap into an already mounted view; record complete measured boundary clearly.
5. Save a synthetic draft with selected ticket, quantities and modifier, wait for successful local acknowledgment, force-stop/kill app (not uninstall). Reopen same user/profile and same build; verify exact target, item count, snapshot price and total. Repeat after an interrupted edit; the last acknowledged transaction remains. Confirm the separate fixture owner/staff profile cannot see the other's draft. No actual credential/production authorization conclusion.
6. Export/screenshot metrics and note dropped/invalid samples, jank, connection state, and any failure. Save raw trace results and hardware evidence beside task QA record. Repeat after fixes. Explicit device results must pass before marking FND-03 VERIFIED; other hardware/printer tests belong to FND-04 and QA-03.

Diagnostic only: flag off by default; timer UI is visible only when enabled. Keep timing samples bounded, no customer or secret data.
