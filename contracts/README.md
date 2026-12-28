# REST and event contracts

The [Master Blueprint](../docs/blueprint/POS_Master_Blueprint_v1.0.md) defines product behavior. Chapter 12 establishes the endpoint inventory, response envelopes, authorization, command IDs and version checks, and the durable event protocol.

[openapi.yaml](openapi.yaml) declares the two operational GET endpoints delivered by FND-01 and the implemented CORE-02 owner email enrollment and native device authentication operations. Both probes return HTTP JSON with a server-issued request ID. They expose process and dependency health. Production ingress and TLS belong to the infrastructure and release gates.

CORE-03 adds the approval list, exact cancellation request, and recent-MFA Owner decision routes. The ticket cancellation transaction uses the stored single-use approval when OPS-02 applies the operation. [Authorization decision](../docs/adr/core-03-authorization.md)

The [v1 event envelope](events/envelope.v1.schema.json) captures the common fields from §12.4. `audience` and `payload` are extensible objects. The owning tasks must define and test concrete event payloads, filter before serialization, and preserve compatibility with supported clients. OPS-03 owns event persistence and publication. OPS-04 owns replay and client reconciliation. Keep the endpoint inventory and the event semantics in the blueprint authoritative while the implementation contracts grow.

Run the schema and example checks from the repository root.

```sh
python tests/integration/foundation.py contracts
```
