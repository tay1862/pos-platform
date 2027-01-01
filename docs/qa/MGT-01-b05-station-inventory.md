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

Initial browser run [53077187373](https://github.com/tay1862/pos-platform/actions/runs/53077187373)
read the empty branch with HTTP 200. Its accessibility diagnostic shows the
empty label in the same node as the heading. The assertion now checks for
that label within the rendered node and verifies the populated station
name disappears after close even when grouped with other text.

Foundation run 53077647892 then reached the widget suite with clean analysis.
Both B05 adapter tests passed. Four station widget fixtures tapped before
the localization delegates and first frame finished. The fixture now waits
before interacting and still keeps the branch-change read pending.

## Refresh failure review correction

After review of the green PR #107 head `9c11f47761fe87c366d0a1fc9742838bff1b4e00`,
the inventory now catches failed reads inside the typed request future before
the next frame subscribes. The error state is separate from a successful empty
list. Closing the panel or changing branches still disposes its subtree.
The regression checks immediate failed refresh and retry before a frame
can run, visible recovery, and the absence of escaped exceptions.

The decoder also rejects the nil UUID, consistent with the station command
domain. The standalone adapter smoke was rerun with this case and passed.
Exact hosted job results are tracked in the Issue #13 handoff.
