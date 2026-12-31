# Local PostgreSQL and API runbook

Use this workflow for a local synthetic database. The Compose stack publishes PostgreSQL on loopback port 55432 and mounts an initialization script to create the `pos_health` connectivity role. It writes development data to a named volume. The role credentials below are synthetic and specific to this configuration.

## Start and check

```sh
docker compose -p pos-dev -f deploy/compose/development.yaml up -d --wait
docker compose -p pos-dev -f deploy/compose/development.yaml ps
DATABASE_URL='postgresql://pos_health:pos_health@127.0.0.1:55432/pos_dev?sslmode=disable' \
  cargo run --locked --manifest-path server/Cargo.toml -p pos-api
```

In a second shell, expect HTTP 200 from both probes.

```sh
curl -i http://127.0.0.1:3001/v1/health/live
curl -i http://127.0.0.1:3001/v1/health/ready
```

`POS_BIND_ADDR` defaults to `127.0.0.1:3001`. Change `POS_POSTGRES_PORT` if 55432 is already in use, and update the URL to match. On a rootless host, the Docker daemon must be able to traverse the checkout path and PostgreSQL must be able to read `deploy/compose/init-postgres.sql`. Use the host’s managed Docker socket.

## Recover

If the API responds but readiness returns HTTP 503, check `docker compose -p pos-dev -f deploy/compose/development.yaml ps` and `logs postgres` via the same Compose project. Check the port and the development role credentials. Stop and start the same Compose project to preserve the named volume. Initialization runs when the volume is empty. Keep existing development data intact if bootstrap or upgrade fails and diagnose before replacing a volume.

To stop PostgreSQL, use `docker compose -p pos-dev -f deploy/compose/development.yaml stop`. Readiness reports HTTP 503 during an outage while liveness continues to report HTTP 200. After PostgreSQL is healthy, a subsequent readiness check returns HTTP 200. [Automated checks](../engineering/development.md#rust-contracts-and-postgresql) exercise this recovery with a dedicated test project.

## Production outbox

To verify OPS-03, run `python tests/integration/ops01_tickets_postgres.py` against a disposable loopback PostgreSQL 17.12 cluster with `PGHOST`, `PGPORT`, `PGUSER` and `PGPASSWORD` configured. The integration fixture provisions temporary database logins and a synthetic restaurant. It tests the worker with the restricted role and a PostgreSQL listener.

For local manual operation, the worker takes `POS_WORKER_DATABASE_URL` from the environment. Use a login that inherits the `pos_worker` role from the CORE-01 bootstrap. Set `POS_OUTBOX_SCOPES` to a JSON array of configured objects containing `tenant_id`, `store_id`, `membership_id` and `user_id`. Scope values must correspond to an active member assigned to each store. The worker uses these values in each transaction and PostgreSQL applies row-level security. With those values configured, start it with `cargo run --locked --manifest-path server/Cargo.toml -p pos-worker`.

Inspect the sanitized worker log and, via scoped operational access, the age of pending `store_notifications` records if delivery stalls. Check connectivity, effective role and membership assignment. Rows remain available after a failed attempt. A listener on `pos_store_notifications` receives references to committed events. The connection can miss hints during downtime. After reconnect, use authorized replay once OPS-04 is available. [Production decision](../adr/ops-03-production.md)

### API process deployment mode and probe scope

Set POS_DEPLOYMENT_MODE=development for isolated health-only/local development. This is also the default for the existing foundation smoke test. Explicit staging or production mode requires all four owner enrollment, owner auth, device auth and runtime database configurations; the process refuses to start if one is missing or empty. The existing DATABASE_URL readiness pool and required owner mail/origin and device pepper inputs remain required where applicable. Set this mode explicitly when packaging a deployment; it is not an approval to release.

The CORE-04 integration driver now also starts the actual configured API executable and worker on a disposable loopback database, checks their normal operation, and terminates them. See [configured process QA](../qa/staging-process-readiness.md).

All configured role pools are probed concurrently (bounded two seconds per probe) without creating duplicate pools. Public readiness remains a generic 200 or redacted 503; liveness does not query databases. This is database connectivity readiness only, not proof of email delivery, worker/outbox progress, tax policy readiness, production load, migration success, or hardware. The worker and external services require separate readiness/monitoring and staging acceptance under Blueprint §13 and QA-04.

### Product media (MGT-01 draft backend)

Private S3-compatible storage is configured at process startup using all five runtime values: `POS_MEDIA_S3_ENDPOINT` (HTTPS origin only), `POS_MEDIA_S3_BUCKET`, `POS_MEDIA_S3_REGION`, `POS_MEDIA_S3_ACCESS_KEY`, and `POS_MEDIA_S3_SECRET_KEY`. Inject credentials at runtime using the deployment's private secret mechanism, not a repository, Docker build argument, command transcript, or public configuration. Production requires complete configuration and HTTPS; non-production may omit all five (media endpoints respond unavailable, other POS requests remain available). Partial configuration always fails startup. `POS_MEDIA_ALLOW_LOOPBACK_HTTP=1` is confined to development/staging loopback test fixtures and forbidden in production.

The bucket must be private, with a service identity scoped to the application's required object prefix and read/head/conditional create permissions. Test conditional creation, exact-repeat recovery, private unsigned reads, bounded signed thumbnails, and failed writes before accepting a provider. An unsigned public bucket, overwrite-only provider, or unsupported conditional request is not acceptable. No provider is selected or provisioned by this checkpoint; exact disposable S3 CI and independent review remain release prerequisites.

Startup preflight validates that media environment values are nonempty and valid Unicode and accepts only 0/1 (or absent) for the loopback override. A loopback override without complete media settings is rejected. Production rejects the override regardless of endpoint. Errors report only safe categories or variable names. The synthetic subprocess script `python3 tests/integration/media_startup_preflight.py` (after the locked debug backend build) checks fail-closed behavior without connecting a provider; complete settings are still not proof a real bucket is available, private, or supports conditional create. The hosted disposable S3 and eventual provider/hardware/owner acceptance remain separate.

For a disposable or explicitly approved staging database, the [database-side product-media readiness audit](../qa/MGT-01-media-readiness-audit.md) counts current references needing review. It verifies reference and immutable receipt consistency only, not object-store existence or orphan status. Do not use a partial/scoped result to certify the whole database; no automated repair or deletion.

The CORE04 driver also exercises a [full-current-schema synthetic logical restore](../qa/current-schema-restore.md) into a separate disposable database and verifies migration checksums and actual configured process startup. This local fixture is not the production backup, PITR or operational recovery procedure; those remain gated.
