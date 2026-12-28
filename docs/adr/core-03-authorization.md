# CORE-03 authorization boundaries

The [Master Blueprint §§5.1, 5.2, 11 and 12](../blueprint/POS_Master_Blueprint_v1.0.md) fixes three restaurant roles and requires current server-side scope. The Rust application layer evaluates its named capabilities. PostgreSQL provides the current membership, individual grant, station and dispatch-device facts through a scoped runtime transaction.

The server establishes transaction-local tenant, store, membership and user context from an authenticated session. RLS confirms that the user, tenant, membership and branch remain active. The runtime adapter verifies the membership epoch and, for a native actor, the active device. For a Staff decision, a branch-specific rule takes precedence over a tenant rule in that branch. The evaluator enforces amount limits in integer LAK and reserves split, refund, and full void for Owner. A Staff decision on started cancellation requires an exact approval.

Kitchen production uses a current assignment to an active station. Production-slip authorization also requires the signed-in device to be bound to the active printer. Operational handlers supply the resolved station and document kind from authorized records. The printing subsystem owns queue claims and output confirmation.

A grant or station assignment change advances the membership epoch in the same transaction. The previous native access token loses authority. An active device can rotate its refresh token to receive the current role and epoch. Revoked sessions and reset PIN credentials still fail refresh. CORE-05 and OPS-04 implement the client snapshot and cache quarantine behavior.

Last-Owner enforcement covers direct membership removal, role or status changes and disabling a shared Owner account. PostgreSQL serializes owner changes through internal per-user and per-tenant lock rows. The lock writes give stronger isolation levels a serialization conflict when a competing change has committed.
