# Kanghan Valley POS Platform

The [POS Master Blueprint v1.0](docs/blueprint/POS_Master_Blueprint_v1.0.md) is the project’s source of truth. Start with [AGENTS.md](AGENTS.md) for engineering instructions.

- [Development guide](docs/engineering/development.md) covers toolchains, local setup, builds and tests.
- [Architecture](docs/engineering/architecture.md) and the [ADR register](docs/adr/README.md) record the approved boundaries and decisions.
- [Project progress](docs/progress.md) shows the status on GitHub and the evidence and gates for each active task.
- [Development backlog](docs/backlog.md) tracks all 32 tasks, dependencies and acceptance evidence.
- [FND-01 evidence](docs/qa/FND-01.md) records actual results for this foundation.
- [Local database runbook](docs/runbooks/local-development.md) covers development PostgreSQL and API probes.

FND-01 supplies Android/iOS and Back Office Flutter bootstraps, a Rust/Axum workspace, a Docker Compose development database, and the initial REST and event contracts. The data and builds are for development only. Production release requires explicit owner approval.
