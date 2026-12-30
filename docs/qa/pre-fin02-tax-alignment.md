# Pre-FIN-02 tax compatibility — REVIEW candidate

Base: exact OPS-02 review head 1cbafa7a26d396830144d43ffb921a6d9416d7a6. This is a separate prerequisite branch; FIN-02 checkout is not implemented or accepted, and OPS-02 remains independently REVIEW.

- Catalog draft validation shares the exact reviewed FIN-01 parser and BasisPoints bounds (0..10,000, accepted explicit group/unit rounding identifiers). Assigning a retained incompatible tax profile to a newly saved product or attempting a new sale using such a profile fails closed. Historical line snapshots are never changed or treated as exempt merely because a profile is incompatible.
- Migration 026 adds a NOT VALID check on current profiles, applying to all new or changed profile rows. It attempts validation using ALTER TABLE (which checks retained rows even under FORCE RLS) and catches only check violations to retain incompatible legacy data for explicit remediation. No policy, tax rate, legal receipt treatment, or price is silently selected.
- The OpenAPI tax draft enum/rate limits match approved arithmetic; legacy read representations remain inspectable.
- Before FIN-02 staging, use the read-only server/db/audit-fin01-tax-policy.sql with a designated authorized administrative audit identity able to see the intended full staging scope (never a tenant-limited runtime connection). Require a validated constraint, zero incompatible current profiles, and a reviewed result for any incomplete historical order snapshot. Fix current config explicitly, then validate the constraint as migration owner. Do not rewrite old immutable order lines or silently settle a malformed historical quote. Historical recovery/compliance policy needs Owner review. The SQL audit is conservative and does not replace typed FIN-01 validation or legal approval.

## Actual validation

Pinned Rust 1.101.0 locked workspace: 35 passed, 13 service-dependent ignored in ordinary test run. Strict Clippy, formatter, git diff --check, OpenAPI 3.1 and 3 response examples; event schema 16 positive/31 negative passed.

Fresh disposable loopback PostgreSQL 17.12, SQLx CLI 0.9.1:
- CORE-04 driver: 2/2 actual integration tests PASS. Migration retained an invalid historical current profile unchanged; rejected invalid insertions at the constraint; synthetic explicit repair then validated the constraint. Read-only audit flagged one intentionally incomplete retained order-line tax snapshot without rewriting it. Owner API rejects negative/out-of-range rates and unsupported rounding, normal catalog and recognized tax policy cases still pass; pure sales resolution rejects incompatible selected profiles.
- OPS-01/03 + complete OPS-02 candidate operations driver: 1/1 actual integration PASS after migration 026, including original station routing, exact approval/rollback, transfer conserved one-kip rounding/discount, and concurrent operations.
- Hosted CI and independent compatibility cross-review pending. Keep the same approved Blueprint; no production infrastructure, live data or real tax policy changes.
