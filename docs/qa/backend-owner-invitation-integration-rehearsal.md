# Backend Owner invitation integration rehearsal — REVIEW candidate

Parents PR31 1bf3df227dda54cdbcf6373cb3b10e0fb6638ef3 and PR32 2a187f63068f204fbdd7f542d459cd885621b108. Exact semantic OpenAPI union 68 paths and 138 schemas; retain existing 69 domain tables and new private invitation credential record only.

Actual fresh PostgreSQL17.12 CORE04 3/3 includes all prior staff, store permissions, role transitions, register, bulk catalog and explicit verified second Owner invitation: independently verified synthetic recipient matching email, wrong account/expiry/revocation/duplicate/retired issuer rejection, concurrent single consumption, selected branch only. OPS1/1 actual synthetic checkout, immutable historical and new receipts. CORE01 migration/restore 69-table PASS; locked Rust38 ordinary (14 integration tests ignored in ordinary run), strict fmt/clippy and OpenAPI/events20/39 PASS.

Raw CORE04 log SHA-256 b3fefac0ac5335eb683b479b83c45648f531acd2ceedea965fcc3a1f22eb325e; OPS e817b8cb1c6464fdd20427ed328e82b0ef5b0ec93d00f664fa6b47ee12441e1f.

FIN02 REVIEW, MGT01/MGT03 IN_PROGRESS; independent security review of privileged invitations, exact hosted CI, remaining management/UI/sync, hardware and owner approval separate. No actual invitation or email sent, no real staff/transactions, no production or main merge.
