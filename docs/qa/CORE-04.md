# CORE-04 catalog and sale snapshots

**Status IN_PROGRESS.** The branch starts at `8d157468ecad366fbec317c880f844f569a171d7`, which records [verified CORE-03](CORE-03.md). [CORE-01](CORE-01.md) supplies the PostgreSQL catalog tables and isolation policies.

## First checkpoint

- `GET /v1/catalog/snapshot` returns the authenticated branch's catalog from a single PostgreSQL statement. Owner or Staff with `catalog.read` can read it. The sale view includes active products, effective branch prices and availability, active options, tax profile metadata and derived station routing.
- Migration 020 gives the branch a catalog version and a routing version. Shared edits advance all branches in that tenant. Branch overrides and routing only advance their branch. Station routes distinguish an active station, explicit no production and unconfigured routing. A product can explicitly inherit its category route.
- The server derives selected options, unit price, tax version and station facts for a future order line. It rejects stale catalog and routing versions, changed prices, invalid required options and unavailable products. The command limit is 100 whole units per requested line. FIN-01 supplies monetary calculation rules beyond unit prices. OPS-01 owns committing the order line and units.

## Actual validation

- `cargo fmt --manifest-path server/Cargo.toml --all` and strict locked workspace Clippy passed.
- `python3 tests/integration/core04_catalog_postgres.py` ran `authorized_sales_catalog_and_historical_price_snapshot` on PostgreSQL 17.12 with SQLx CLI 0.9.1. Staff received branch-specific prices, availability and routing. An anonymous request and a Kitchen session received errors. The test verified archived and foreign product exclusion, active and required options, checked price conflicts and a missing active station. A price change altered a future line and preserved the historical committed line, station, tax and modifier snapshot.
- `python tests/integration/foundation.py contracts` and `actionlint` passed.

The subsequent checkpoint adds scoped versioned catalog commands and validates their effects through the real API.
