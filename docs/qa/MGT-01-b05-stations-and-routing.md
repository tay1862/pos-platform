# MGT-01 B05 station inventory and routes integration

Status is **REVIEW**. The common parent is PR #106
`377c486d13e85adb857434286026bb44edd35439`, tree
`3535f0af415bf9a1aa747d28170ae1821f6fb799`.

The two exact merge parents are:

| Parent | Commit | Tree | Verified parent evidence |
| --- | --- | --- | --- |
| PR #107 station inventory | `aabb37a1f6ffcd0aa9d6bb1e05f6a8b7fbc16488` | `d46e91c81928afdcae170e6269211e601a01876d` | Foundation 53079320232 4/4, image 53079320255, browser 53079320243 on its one startup retry |
| PR #108 route overview | `09adde36f2867efc9823de343d4ecf49078a1135` | `1990424298a22e343cdcbd4ffa3c780aa8deb6b1` | Foundation 53080529217 4/4, 105 Back Office tests, browser 53080529211 real empty route GET/refresh, no writes |

Both panels use independent type, Owner, branch and reader keys. The shared
browser gateway preserves the two existing GET adapters and optional target
name reads. The station inventory and route panel models, widgets, unit
tests and QA records retain their respective parent contents. The two empty
browser scenarios and all previous catalog assertions are preserved.

The disposable browser fixture exercises populated routes after all prior
unconfigured catalog assertions. It seeds an explicit category-to-station
route and an explicit product inheritance row through the existing API.
The observation interval checks the rendered rows, lazy category and
product details, retained snapshots and zero UI writes. Production route
behavior, permissions and APIs are unchanged. Both inventory responses
remain unpaginated on the wire.

Independent local review of exact PR #108 found no blocking discrepancy
against the current contract. Standalone pinned Dart 3.14.4 smoke passed
all five route kinds, lazy name lookup, empty and three malformed variants.
The merge preflight uses pinned Dart formatting, exact parent and tree
checks, `node --check tests/integration/core02_browser.mjs`, and
`git diff --check`. Hosted integration runtime results are recorded in
Issue #13. Physical-device and production checks are **NOT_RUN**.
