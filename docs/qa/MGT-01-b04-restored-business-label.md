# B04 restored business context

Independent ordinary UI slice based on green PR97 `ab51d66e4c9237a3515d8a903d6c04c7c32f4d94`; PR98 configured-route browser evidence remains separately incomplete. Blueprint §10 requires tenant/store context in Back Office. Previously both B04 draft forms showed a raw UUID after reload, when the selected name was no longer held in memory.

When opening either B04 section without a known name, resolve only the exact confirmed tenant ID using the existing business discovery reader, up to 20 pages, stopping on missing/repeated cursor. Explicit loading/unavailable ID fallback retains draft editing; no scope selection, command, new endpoint, server/authority change, or persistent cache. The resolved display label is shared across the sections, known labels avoid a discovery request, and stale scope/reader results are ignored. The card and form state remain keyed by current configuration scope/kind.

Widget coverage: delayed second-page exact match and retained category text, shared label on modifier editor without duplicate requests, known label without request, failure and repeated-cursor fallback, changed workspace with late response. Existing compiled-browser test now requires the actual successful discovery GET and expected fixture business name after reload, retaining prior unchanged snapshots/no-mutation assertions. Local full Flutter and browser not run; hosted validation pending publication.

## Explicit retry follow-up

PR99 exact `32ebf433e16c2cc1e4934176ee0da901880de24c` passed Foundation 53011859454 and actual browser 53011859623, all 5/5; all four added widget tests and actual browser evidence passed. Follow-up exposes an ordinary retry only after a failed name lookup, never for known or pending names. The same keyed panel/draft remains mounted during retry; repeated activation of an old button cannot start an extra request. Added widget regression: failed read, edit category draft, retry, visible loading/current ID, recovered exact business name, unchanged edited text throughout. Existing tests retained. No authority, API, server, writer or actual browser harness change. Full new hosted CI pending.
