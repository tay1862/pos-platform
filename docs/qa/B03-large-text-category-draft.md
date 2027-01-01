# B03 category selection at enlarged Lao text

Status: REVIEW. Independent ordinary B03 draft UI slice on exact green
PR #123 (`6a883e95b0ae7018e73377c8354c923c7261d103`).

The existing local-only product draft picker used the default fixed-height
menu rows and ellipsized category labels. Shared-prefix Lao labels can lose
the distinguishing suffix at enlarged text. The existing `PosCompact.largeText`
threshold now selects a non-dense, variable-height picker with wrapping labels
and a 48 dp minimum item height; normal-density layout remains unchanged.
No category lookup, selection ID, archived-state, draft, or API behavior changes.

New widget regressions use 320 and 390 dp widths at 200% text, similar Lao
category names, selection, visible suffix geometry and unchanged draft fields.
Local pinned Dart formatting and Git diff checks PASS; full Flutter runtime
NOT_RUN locally. Hosted validation pending. Physical device text scaling,
VoiceOver/TalkBack and full UX-02 acceptance remain NOT_RUN. No production claim.
