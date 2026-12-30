# Backend catalog integration rehearsal — REVIEW candidate

Parents: PR27 exact head 1e1fdeec621fee2ec578f5244807bc4a58c1730a (management, register, FIN02) and PR28 exact head fee60e4fa8acab7652c69ab94efc6bf8f73e36f9 (atomic shared/store bulk product edits). OpenAPI exact semantic union 65 paths/136 schemas; preserve all test scenarios and source branch boundaries.

Actual PostgreSQL 17.12 tests through real API routes: synthetic Owner creates Staff, activates individual PIN, binds register and grants payment authority, then staff checks out. New combined regression creates a ticket at old catalog price, Owner applies a branch-specific bulk override, stale price new ticket rejected, new ticket uses new price, both old and current tickets settle exactly and receipts preserve each immutable price. Existing CORE04 combined suite validates employee/permission/register/device and bulk patch atomicity, conflict and branch isolation. OPS suite 1/1; CORE04 3/3; locked workspace 38 ordinary tests (14 ignored database-specific in ordinary execution). Strict fmt/Clippy, OpenAPI contract and event checks. CORE01 clean/upgrade/rollback/restore, 69 expected tables.

Local log SHA-256: OPS e775a7fbbdeef1ac62ab49a083c2b5fdf713fdc6eb33d1f8ec53d978b09e2f61; CORE04 ce313d76ff21fe96dd60904456d95ca26022a3edf849bfcb2420432b63062555.

No main merge or production deploy. All data and tenders synthetic, no live staff or hardware. FIN02 remains REVIEW; MGT01, MGT03 remain IN_PROGRESS. Hosted CI and independent exact-head review, UI/sync, print, hardware and remaining Blueprint tasks are pending.
