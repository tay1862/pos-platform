# MGT-01 B05 production station inventory

Status is **REVIEW**. Scope is the selected Owner branch's read-only station
configuration. Base is PR #106 commit
`377c486d13e85adb857434286026bb44edd35439`, tree
`3535f0af415bf9a1aa747d28170ae1821f6fb799`.

The panel reads `GET /v1/stations` on open, refresh or retry through the
existing Owner browser gateway. It shows name, configured active state,
configured icon, target time in seconds, KDS enabled state, and version.
The decoder discards membership IDs and the panel does not render station
IDs. The workspace's Owner, branch and reader key closes the inventory
when scope changes. Closing the panel also discards its pending result.

The current contract is a single array with no cursor. The panel displays
the returned list and keeps the existing browser response size guard.
A failed read has an explicit retry. There are no station, routing or
membership controls in this slice.

## Checks

| Check | Local result |
| --- | --- |
| Pinned Dart 3.14.4 standalone smoke against `OwnerStationInventory` | PASS, exact path, projection, immutable list and six malformed payloads |
| `dart format --output=none --set-exit-if-changed` on the five changed Dart files | PASS, zero changes |
| `node --check tests/integration/core02_browser.mjs` | PASS |
| `git diff --check` | PASS |
| Pinned Flutter analyzer, widgets and connected build | NOT_RUN locally, covered by the existing Foundation workflow |
| Compiled browser rehearsal with disposable PostgreSQL | NOT_RUN locally, covered by the existing Owner web workflow |
| Device and field checks | NOT_RUN |

The browser fixture mounts the existing production routes only in the
test router. It verifies a real empty branch, seeds two synthetic station
configurations using the existing test API, then verifies rendered values,
refresh, close, unchanged server snapshots and zero UI writes. Widget
regressions cover branch replacement during a pending read, bad response,
retry, locale changes and a 320 dp layout at 200% text.


Initial Foundation run 53077187372 stopped at one test-only
`curly_braces_in_flow_control_structures` lint before the Back Office widget
suite. The follow-up uses a block in the existing failed-read test.
