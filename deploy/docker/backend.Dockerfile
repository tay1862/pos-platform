# syntax=docker/dockerfile:1
# Build context: server/ (never the repository root).
FROM rust:1.101.0-bookworm@sha256:2c873f08f668851095c2df73442a1a3097ba696d5a3ad46b05b52b69cf6b2e19 AS builder
WORKDIR /build
COPY Cargo.toml Cargo.lock ./
COPY crates/ crates/
RUN cargo build --release --locked --bin pos-api --bin pos-worker

FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libgcc-s1 \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
USER 10001:10001

FROM runtime AS api
COPY --from=builder /build/target/release/pos-api /usr/local/bin/pos-api
ENV POS_DEPLOYMENT_MODE=staging POS_BIND_ADDR=0.0.0.0:3001
EXPOSE 3001
ENTRYPOINT ["/usr/local/bin/pos-api"]

FROM runtime AS worker
COPY --from=builder /build/target/release/pos-worker /usr/local/bin/pos-worker
ENTRYPOINT ["/usr/local/bin/pos-worker"]
