# Backend container packaging — REVIEW candidate

Blueprint §13, provider-independent image packaging only. Based on the readiness candidate. No registry publication, infrastructure provisioning or actual deployment. Not QA-04 sign-off.

## Build and smoke test

From repository root, with Docker available:

```sh
docker build --target api -f deploy/docker/backend.Dockerfile -t pos-api:local server
docker build --target worker -f deploy/docker/backend.Dockerfile -t pos-worker:local server
bash deploy/docker/smoke-backend.sh
```

The targets use a locked Rust workspace, digest-pinned official Rust 1.101.0/Bookworm and Debian Bookworm slim images, Debian CA roots and libgcc runtime packages. Base manifests are pinned; apt security updates can change installed package versions, so this is not a claim of byte-for-byte reproducible images. The build context is restricted to server workspace manifests and sources; runtime contains only its selected binary and required OS libraries, runs as numeric UID/GID 10001, and embeds no service configuration or credentials. API defaults to staging (fails closed when configuration is missing), binds inside the container, and should be routed through Caddy only. Worker requires its explicit scoped runtime configuration. Supply distinct least-privilege secrets at runtime; never pass database credentials as build arguments. Do not publish PostgreSQL/API directly to the public network.

Synthetic CI builds both targets on an isolated GitHub Linux runner, verifies non-root identity and missing-config rejection, starts a disposable pinned PostgreSQL on a private Docker network, and checks API liveness/readiness with the development health role. It then stops the disposable DB to verify readiness 503 with liveness still 200. It performs no real sales, mail, worker dispatch, or production migrations. The smoke intentionally uses the health-only development mode; it is **not** a full staging role/configuration, Caddy TLS, backup/restore, load, or production test.

## Evidence

Local: official base manifest digests resolved from Docker Registry, shell syntax checked using bash -n and git diff --check. Docker daemon/CLI unavailable in this environment; image build and runtime smoke NOT_RUN locally. Hosted image workflow is required before treating packaging as verified. Independent review remains required.
