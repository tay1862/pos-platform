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
