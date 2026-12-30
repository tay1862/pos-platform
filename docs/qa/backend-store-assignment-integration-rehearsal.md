# Backend employee branch assignment integration rehearsal — REVIEW candidate

Parents PR33 c8d03e66d7b4938ff1d52a034b4eccbc2b7ea91a and PR34 3519bddb5e3d91b979442ba0fe72af7a63f68d19. Exact OpenAPI semantic union 70 paths/140 schemas; retain 69 domain tables and private auth records. No architecture change.

Actual fresh PostgreSQL17.12 CORE04 3/3 with previous employee, verification, Owner role invitation, register, pricing/bulk, role and permissions, plus versioned branch assignment lifecycle including target device/code revocation, guard for unresolved checkout and current grants, scoped authority and sibling refresh. Shared membership command lock protects in-flight transactions from crossing deactivation. Actual synthetic OPS1/1 including checkout/receipt history and branch-price update; CORE01 69-table clean, upgrade/rollback/restore. Locked Rust38 ordinary (14 database-specific ignored in ordinary run), strict fmt/clippy and OpenAPI/events20/39 passed. Raw logs CORE04 ad7d38033eb46b1af23df34c2eb3bb4059ef417ddf2bd4d437ce3b91a4a8c73d; OPS 4f6c854a80fac7e8a4c7a6a0140db46c5c0225a2bd6e2c4c92c2eccbae8cb16d.

No real shop data, funds, invitations, device/print test or deployment. FIN02 REVIEW, MGT01/MGT03 IN_PROGRESS. Independent security review and exact CI mandatory; explicit globally scoped employee edits and all downstream UI/sync/physical gates remain open.
