# CORE-03 authorization boundaries

The [Master Blueprint §§5.1, 5.2, 11 and 12](../blueprint/POS_Master_Blueprint_v1.0.md) fixes three restaurant roles and requires current server-side scope. The Rust application layer evaluates its named capabilities. PostgreSQL provides the current membership, individual grant, station and dispatch-device facts through a scoped runtime transaction.

The server establishes transaction-local tenant, store, membership and user context from an authenticated session. RLS confirms that the user, tenant, membership and branch remain active. The runtime adapter verifies the membership epoch and, for a native actor, the active device. For a Staff decision, a branch-specific rule takes precedence over a tenant rule in that branch. The evaluator enforces amount limits in integer LAK and reserves split, refund, and full void for Owner. A Staff decision on started cancellation requires an exact approval.

Kitchen production uses a current assignment to an active station. Production-slip authorization also requires the signed-in device to be bound to the active printer. Operational handlers supply the resolved station and document kind from authorized records. The printing subsystem owns queue claims and output confirmation.

A grant, station assignment, or membership role change advances the permission epoch in the same transaction. The previous native access token loses authority. An active device can rotate a session issued by the native authentication service to receive the current role and epoch. A membership disable or identity replacement also advances the session floor. Sessions issued before that change stay invalid after the membership is restored. Revoked sessions and reset PIN credentials still fail refresh.

Store unassignment and inactive stations are checked from the current database state. MGT-03 owns the management commands for those changes. CORE-05 and OPS-04 implement the client snapshot, permission notifications and cache quarantine.

Last-Owner enforcement covers direct membership removal, role or status changes and disabling a shared Owner account. PostgreSQL serializes owner changes through internal per-user and per-tenant lock rows. The lock writes give stronger isolation levels a serialization conflict when a competing change has committed.

## Exact cancellation

The API records the current ticket version, selected unit IDs and job versions, and the requester's reason. A canonical payload hash covers those fields. PostgreSQL loads the affected products and gross amount from the locked order units and committed lines. The Staff permission for started units applies to their checked gross amount. A mixed batch also needs the waiting-cancel permission for its waiting units. The transition compares the resolved item details and amount with the Owner's recorded review.

The Owner decision requires the exact HTTPS origin, an active selected store, and a passkey sign-in within the last five minutes. After the ticket and approval locks are acquired, the decision revalidates and locks the browser family through the dedicated authentication pool. The runtime transaction checks the scoped membership and the session and MFA deadlines while it records the decision. The two-minute approval belongs to the original Staff member, store and permission epoch.

Requests and decisions are idempotent by tenant command ID, actor and payload. At execution the store transaction locks the ticket and units, rechecks current permissions, verifies the approved payload and consumes it once. The approval consumption and the downstream cancellation share the same transaction and audit history. OPS-02 supplies the business mutation. OPS-03 and OPS-04 own the committed notification stream and replay.

The approval routes are enabled by `POS_RUNTIME_DATABASE_URL` with the dedicated `pos_runtime` login. Apply migrations through 019 alongside the established Owner and native authentication provisioning. The runtime login check enforces role separation from the probe, credential, worker and migration privileges.
