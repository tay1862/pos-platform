# Connected Back Office locale rehearsal

Status: REVIEW. Test-only extension of exact green PR118 `b52edad2150866b65ac78bf0ee68143ece726121` / tree `66402ad20ec4f09ca3a1d1b7c6ecb975d4bc8261`, hosted 5/5 with 124 Back Office tests. Blueprint Lao-first multilingual design. No application or API source changes.

After the earlier B04 paging scenario leaves its unsaved modifier-group draft open, switch Lao → English → Thai → Lao through actual visible language controls. Check each draft field/action and translated change preview, the exact local preview after workspace navigation, and hidden draft fields in the other workspace. Open English B11 branch settings and Thai B05 station inventory, verify their actual existing selected-branch GETs and translated labels with fixture data, return to the draft. Independent record snapshots before and after must match; no UI writes. All earlier browser assertions remain. This is representative synthetic control/render/retention coverage, not a complete translation audit or real device/accessibility acceptance.

Local Node syntax and Git diff checks pass; compiled browser/full runtime NOT_RUN locally, hosted pending.
