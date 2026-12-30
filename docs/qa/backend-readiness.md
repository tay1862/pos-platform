# Backend API deployment readiness — REVIEW candidate

Base independently reviewed OPS-03 head dc840c65ab4195c18ab96017ae72cd183192c1e6. Provider-neutral Blueprint §13 hardening only, not QA-04 acceptance or a live deployment.

- Existing role-specific connection pools expose a connectivity-only probe; no additional DB pools, credentials, or privileged connections. All configured pools probe concurrently with the existing bounded two-second timeout. Redacted public readiness fails if any configured database pool is unavailable; public liveness remains independent.
- Explicit POS_DEPLOYMENT_MODE=staging or production requires all owner enrollment, owner auth, device auth and runtime database settings before process startup. Development retains its existing health-only defaults; unknown process mode fails closed. Existing SMTP, origin, PIN pepper and database role checks remain in place. No new provider or actual service is provisioned.
- Database connectivity is not assurance of email delivery, migration/version compatibility, worker health/outbox lag, finance completion, actual network latency or staging/production acceptance. Separate QA-04 and owner approval still apply.

## Actual validation

Pinned local Rust 1.101.0: formatter and strict Clippy all targets pass; locked Rust workspace 17 tests pass, 14 service-dependent cases ignored ordinary run. Separate fresh PostgreSQL 17.12 CORE-04 driver 3/3 pass, including actual healthy role pool, unavailable probe redacted 503 and live 200. Locked build of API and worker passes. Starting the built API with explicit staging and missing role databases exits 1 and reports required configuration without a credential. No actual deploy, email, money or hardware used. Hosted CI and independent review pending.

## Private media startup preflight (follow-up)

Production must have complete HTTPS private media settings; staging/development may omit all media settings, but partial, blank, invalid Unicode, malformed endpoints, invalid loopback flag, and non-loopback HTTP are rejected. Production never allows loopback override. Configuration errors avoid echoing supplied values and the decision is covered by isolated unit tests without mutating process environment. The fixture subprocess runs the actual built API binary with only synthetic environment values, invalid configurations and no real database/provider path. Actual locked Rust46 ordinary tests and strict Clippy passed; locked API/worker workspace build PASS; five subprocess checks PASS (partial dev, malformed Unicode credential, redacted endpoint, missing production media, production loopback rejection). Added subprocess test to Foundation CI. This is configuration evidence only; real provider, deployment infrastructure, health policy and other release gates remain unaccepted.
