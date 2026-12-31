# MGT-01 B02 connected Owner Products

Status is **REVIEW** for this read-only slice. The source is based on PR #74 head
`e5a2db333143c6b59154ea9947eee377aa239c37`, tree
`a19136a4e0ac3cf4dd27064980d3bc7c4f535af3`. Its selector independently passed
10 tests locally. All four hosted Foundation jobs passed on [run 52901249254](https://github.com/tay1862/pos-platform/actions/runs/52901249254).

## Behavior

- The connected Owner workspace opens Products under the branch confirmed by
  the existing shell. Reads use the existing same-origin browser gateway.
- `GET /v1/products` submits a bounded literal query for name, SKU or barcode.
  Category, archive status, and selected-branch availability are separate
  filters. Their defaults include all statuses, as before.
- The initial sort is UUID ascending. Name, SKU and effective branch price
  sorts use the existing server order and UUID cursors. The displayed branch
  price uses the override when present, including zero, or the base price.
- Previous and next use the server's opaque cursors. Search, filters, sort or
  page-size changes start a new cursor sequence. Category options are also
  paginated through `GET /v1/categories`. Superseded responses are discarded.
  Changing branch discards the Products view and its cursor sequence.
- The desktop table uses shared compact spacing and status chips. The
  responsive view uses stacked cards for narrow windows or enlarged text.
  Labels use the existing Lao-first Lao, English and Thai localization.
- The B02 bulk edit and later catalog write flows remain outside this slice.

## Local evidence

Ran from `apps/backoffice` with Flutter 3.50.4 and Dart 3.14.4, the pinned local
SDK on `PATH`, a populated `PUB_CACHE` and
`FLUTTER_SUPPRESS_ANALYTICS=true`.

| Command | Actual result |
| --- | --- |
| `flutter pub get --offline --enforce-lockfile` | PASS |
| `dart format --output=none --set-exit-if-changed lib test` | PASS, zero changes |
| `flutter analyze --no-pub` | PASS, zero issues |
| `flutter test --no-pub --reporter expanded` | PASS, 17 tests, zero skips |
| `flutter build web --release --no-pub --no-web-resources-cdn --dart-define=POS_OWNER_LIVE=true --output=/workspace/scratch/7c3622aef245/b02-web-build-final` | PASS, including the Wasm dry-run |

The added synthetic tests cover localized query serialization, opaque cursors,
default parameters, effective price and zero overrides, category paging,
malformed responses, UI filter and cursor resets, late searches, branch
switches and the 200% text fallback. Backend-driven browser E2E and on-device
checks are **NOT_RUN**. The PR does not verify CORE-05 or MGT-01.

[Lao desktop screenshot at 1280 × 950](images/MGT-01-b02-owner-products-lao.png)
shows the actual Flutter Owner widget with synthetic fixture rows and the
packaged fonts. The capture passed in `flutter test`. The local Chromium
launcher had no browser executable, so connected browser E2E remains unrun.
