# MGT-01 B03 connected read-only product details

Status is **REVIEW**. Base is exact PR #78 head
`b27e17f584d44c31107945412522310d88a3d2aa`, tree
`cc2194287fc70d1f0affd71d37af630086e09754`.

Select the product name in the B02 table or narrow list to open its B03 detail
panel. Back or Escape returns to the current list and its existing scope,
filters, page and scroll position. The detail and any outstanding references
are discarded when the panel is closed or the workspace branch changes.

The existing same-origin Owner transport reads `GET /v1/products/{id}`
and maps the current ProductSettings response. Shared base price and effective
branch price are shown separately, including a zero-price override. The panel
shows independent shared archive and branch availability states and both
versions. It shows whether an image is attached and never loads the image or
retains or renders its private reference. The existing category and modifier
group detail routes supply names, with an explicit ID fallback. Modifier
names load six at a time on demand. This read-only slice has no write controls.
Product editing and station routing remain separate B03 work.

## Local evidence

Ran from `apps/backoffice` on Flutter 3.50.4 and Dart 3.14.4, with the populated
local `PUB_CACHE` and `FLUTTER_SUPPRESS_ANALYTICS=true`.

| Command | Result |
| --- | --- |
| `flutter pub get --offline --enforce-lockfile` | PASS |
| `dart format --output=none --set-exit-if-changed lib test` | PASS, zero changes |
| `flutter analyze --no-pub` | PASS, zero issues |
| `flutter test --no-pub --reporter expanded` | PASS, 30 tests, zero failures, zero skips |
| `flutter build web --release --no-pub --no-web-resources-cdn --dart-define=POS_OWNER_LIVE=true --output=/workspace/scratch/7c3622aef245/b03-web-build` | PASS, including the Wasm dry-run |

The first suite run caught a retry callback returning a future to
`setState`. The handler now starts the read before the synchronous state
update. The final suite includes retry, view and branch invalidation, and
390 dp layout at 200% text.

Backend-driven browser E2E and field/device checks are **NOT_RUN**.

The [Lao desktop screenshot](images/MGT-01-b03-product-details-lao.png)
shows the actual Flutter Owner detail panel at 1280 × 950. It was rendered
with packaged fonts and a synthetic branch, product and modifier groups in a
separate widget capture. It does not exercise the live backend.
