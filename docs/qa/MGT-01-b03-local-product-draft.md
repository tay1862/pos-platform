# MGT-01 B03 local product edit draft

Status is **REVIEW** for the local draft slice. Base is exact PR #82 commit
`fa7b716f71b2d381ad2596a30136375a367a2861`, tree
`6de233eacdd2ce50283b6d2d4df9bf773245742d`.

The read-only Owner detail opens a draft prefilled from the existing versioned
ProductSettings response. The draft accepts name, SKU, barcode, whole-LAK
shared base price, and category. Invalid review leaves all raw input intact.
Returning to detail and reopening within the same active Owner workspace
keeps the draft. The detail continues to show the server's current product.
The draft shows a notice if that product version changed after the draft began.
Drafts live in the active workspace's memory and are scoped by its branch.
Closing the workspace, switching branch or reloading the page ends that
in-memory draft session.

The connected writer awaits confirmation of the
[product PATCH scope contract](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8249618260).
The draft uses the existing ProductSettings and category reads. It neither
builds nor sends a mutation and leaves all current product fields untouched.

## Local evidence

Flutter checks are intended to run from `apps/backoffice` with pinned Flutter 3.50.4 / Dart 3.14.4 and
`FLUTTER_SUPPRESS_ANALYTICS=true`.

| Command | Actual result |
| --- | --- |
| `flutter pub get --enforce-lockfile` | NOT_RUN locally |
| `dart format --output=none --set-exit-if-changed lib test` | NOT_RUN locally |
| `flutter analyze --no-pub` | NOT_RUN locally |
| `flutter test --no-pub --reporter expanded` | NOT_RUN locally |
| `flutter build web --release --no-pub --no-web-resources-cdn --dart-define=POS_OWNER_LIVE=true --output=/workspace/scratch/7c3622aef245/b03-draft-web` | NOT_RUN locally |

Standalone Dart 3.14.4 smoke against the actual draft model passed with the
existing product version, shared amount versus branch override, integer
bounds, and multilingual and control-character validation. Local Flutter
bootstrap stopped before package resolution and widget execution. Check the
exact draft PR workflow for hosted Flutter evidence.

Backend-driven browser E2E and device checks are **NOT_RUN**.


The preview displays the SKU trimmed and lowercased while keeping the raw
input. Category status differentiates active, archived, unknown, off-page,
failed and missing reads. An unresolved selection is labelled as such.
