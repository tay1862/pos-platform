# MGT-01 B02 restored branch label

Status is **REVIEW**. Base is exact PR #76 commit
`34eb7174c52f88b4b50a937db8bcb42c94ac4aea`, tree
`86802719279ab7dd1edc80e146fff1fab131c5f9`.

The active Owner branch label sits above the Products view. On restore it
loads the name from the existing `GET /v1/stores/{id}` using the confirmed
selected-branch ID and existing browser transport. A lookup failure shows
that confirmed ID. A mismatched profile ID or missing or blank name also
uses the fallback. Explicit branch selection continues to use the branch
name returned by the selector after the existing confirmation. Branch changes
and workspace reset remove the label and discard late profile results.

## Local evidence

Commands ran from `apps/backoffice` using Flutter 3.50.4 and Dart 3.14.4,
a populated `PUB_CACHE`, and `FLUTTER_SUPPRESS_ANALYTICS=true`.

| Command | Result |
| --- | --- |
| `flutter pub get --offline --enforce-lockfile` | PASS |
| `dart format --output=none --set-exit-if-changed lib test` | PASS, zero changes |
| `flutter analyze --no-pub` | PASS, zero issues |
| `flutter test --no-pub --reporter expanded` | PASS, 22 tests, zero skips |
| `flutter build web --release --no-pub --no-web-resources-cdn --dart-define=POS_OWNER_LIVE=true --output=/workspace/scratch/7c3622aef245/b02-label-web-build` | PASS, including the Wasm dry-run |

Backend-driven browser E2E and field/device verification are **NOT_RUN**.

The [Lao desktop screenshot](images/MGT-01-b02-selected-branch-label-lao.png)
shows the actual Flutter Owner widget with a restored synthetic branch name
and synthetic product rows at 1280 × 950. The capture ran as a separate
Flutter widget test and is separate from the 22-test repository suite.
