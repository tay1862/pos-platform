# REST and event contracts

The [Master Blueprint](../docs/blueprint/POS_Master_Blueprint_v1.0.md) defines product behavior. Chapter 12 establishes the endpoint inventory, response envelopes, authorization, command IDs and version checks, and the durable event protocol.

[openapi.yaml](openapi.yaml) declares the two operational GET endpoints delivered by FND-01 and the implemented CORE-02 owner email enrollment and native device authentication operations. Both probes return HTTP JSON with a server-issued request ID. They expose process and dependency health. Production ingress and TLS belong to the infrastructure and release gates.

CORE-03 adds the approval list, exact cancellation request, and recent-MFA Owner decision routes. The ticket cancellation transaction uses the stored single-use approval when OPS-02 applies the operation. [Authorization decision](../docs/adr/core-03-authorization.md)

CORE-04 adds the branch sales snapshot and versioned Owner catalog commands. A scoped Staff grant also permits branch availability edits. The snapshot carries the committed branch cursor alongside its catalog and routing revisions. [Catalog decision](../docs/adr/core-04-catalog.md)

OPS-01 adds named ticket creation (atomic with round 1), independent round appends, ticket rename, ticket reads, and reusable ticket name presets (`/v1/tickets*`, `/v1/ticket-name-presets*`), all denied to Kitchen. [Ticket decision](../docs/adr/ops-01-tickets.md)

The [v1 event envelope](events/envelope.v1.schema.json) defines shared fields from §12.4, the `catalog.updated` invalidation payload, and the `ticket.created`, `ticket.updated` (`round_appended`), and `ticket.renamed` payloads restricted to `OWNER` and `STAFF` (`ticket.read_all`). Catalog and ticket changes write their events and `store_notifications` outbox rows inside the business transaction. OPS-03 owns production jobs, production events, and the shared publisher. OPS-04 owns authorization-filtered replay and client reconciliation.

Run the schema and example checks from the repository root.

```sh
python tests/integration/foundation.py contracts
```
