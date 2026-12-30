#!/usr/bin/env bash
# Synthetic local/CI container smoke; never point this at an existing database.
set -euo pipefail
suffix="${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}-$$"
network="pos-image-smoke-$suffix"
db="pos-image-db-$suffix"
api="pos-image-api-$suffix"
cleanup() {
  docker rm -f "$api" "$db" >/dev/null 2>&1 || true
  docker network rm "$network" >/dev/null 2>&1 || true
}
trap cleanup EXIT
docker build --target api -f deploy/docker/backend.Dockerfile -t pos-api:smoke server
docker build --target worker -f deploy/docker/backend.Dockerfile -t pos-worker:smoke server
for image in pos-api:smoke pos-worker:smoke; do
  test "$(docker run --rm --entrypoint id "$image" -u)" = 10001
done
# Verify fail-closed service startup without injecting real configuration.
if docker run --rm pos-api:smoke > /tmp/pos-api-config-"$suffix".log 2>&1; then
  echo "API unexpectedly started without configuration" >&2
  exit 1
fi
grep -F 'POS_OWNER_ENROLLMENT_DATABASE_URL is required for staging' /tmp/pos-api-config-"$suffix".log
if docker run --rm pos-worker:smoke > /tmp/pos-worker-config-"$suffix".log 2>&1; then
  echo "Worker unexpectedly started without configuration" >&2
  exit 1
fi
grep -F 'POS_WORKER_DATABASE_URL is required' /tmp/pos-worker-config-"$suffix".log
rm -f /tmp/pos-api-config-"$suffix".log /tmp/pos-worker-config-"$suffix".log

docker network create "$network" >/dev/null
docker run -d --name "$db" --network "$network" --network-alias postgres \
  -e POSTGRES_DB=pos_dev -e "POSTGRES_PASSWORD=$(openssl rand -hex 24)" \
  --mount "type=bind,source=$PWD/deploy/compose/init-postgres.sql,target=/docker-entrypoint-initdb.d/01-local-login.sql,readonly" \
  postgres:17.12-alpine3.23@sha256:57a828ad76b719bbed499fc30f71754bbe37d78c8c4c990a1a2096380b8d7ca5 >/dev/null
for attempt in $(seq 1 60); do
  if docker exec "$db" env PGPASSWORD=pos_health psql -h 127.0.0.1 -U pos_health -d pos_dev -Atqc 'SELECT 1' >/dev/null 2>&1; then break; fi
  sleep 1
done
docker exec "$db" env PGPASSWORD=pos_health psql -h 127.0.0.1 -U pos_health -d pos_dev -Atqc 'SELECT 1'
docker run -d --name "$api" --network "$network" --read-only --cap-drop ALL \
  --security-opt no-new-privileges --publish 127.0.0.1::3001 \
  -e POS_DEPLOYMENT_MODE=development -e DATABASE_URL=postgresql://pos_health:pos_health@postgres:5432/pos_dev \
  pos-api:smoke >/dev/null
port="$(docker port "$api" 3001/tcp | cut -d: -f2)"
base="http://127.0.0.1:$port/v1/health"
for attempt in $(seq 1 30); do
  if curl --fail --silent --max-time 3 "$base/ready" >/dev/null; then break; fi
  sleep 1
done
curl --fail --silent --show-error --max-time 3 "$base/live" | python3 -c 'import json,sys; assert json.load(sys.stdin)["data"]["status"]=="live"'
curl --fail --silent --show-error --max-time 3 "$base/ready" | python3 -c 'import json,sys; assert json.load(sys.stdin)["data"]["status"]=="ready"'
docker stop "$db" >/dev/null
test "$(curl --silent --show-error --max-time 5 --output /dev/null --write-out '%{http_code}' "$base/ready")" = 503
curl --fail --silent --show-error --max-time 3 "$base/live" | python3 -c 'import json,sys; assert json.load(sys.stdin)["data"]["status"]=="live"'
echo "PASS: non-root images, missing-config rejection, API health-only startup, PostgreSQL outage readiness, independent liveness."
