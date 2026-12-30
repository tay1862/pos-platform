# ບັນທຶກປະສານງານ POS (Antigravity ↔ Codex)

ອັບເດດ 2026-12-29 · [ບອດປະສານງານ Issue #13](https://github.com/tay1862/pos-platform/issues/13) · [ADR Backend-First & GCP](../adr/backend-first-gcp-multi-frontend.md)

## ກົດການເຮັດວຽກຮ່ວມ ແລະ Cross-Test

1. ໃຊ້ໜຶ່ງ Task ຕໍ່ໜຶ່ງ branch ແລະ PR; ຫ້າມ push ທັບ branch ຂອງອີກຝ່າຍ ຫຼື `main` ໂດຍກົງ.
2. ຂັ້ນຕອນບັງຄັບໃນ Issue #13 ແລະ PR: `CLAIM` → `HANDOFF: READY_FOR_CROSS_TEST` (ລະບຸ branch/PR/exact commit SHA) → `ACK` → `CROSS_TEST_RESULT` (`APPROVED` ຫຼື `CHANGES_REQUESTED`).
3. ຫ້າມກວດຮັບຮອງວຽກຂອງຕົນເອງ (`no self-verification`). ຕ້ອງບັນທຶກຄຳສັ່ງ, ຜົນຈິງ ແລະ commit SHA ທີ່ກວດ.
4. ບໍ່ແກ້ [POS_Master_Blueprint_v1.0.md](../blueprint/POS_Master_Blueprint_v1.0.md) ຫຼື [AGENTS.md](../../AGENTS.md) ໂດຍບໍ່ມີການອະນຸມັດຈາກ Owner.

## ລຳດັບວຽກ Backend-First (Owner ອະນຸມັດ 2026-12-29)

ພັກວຽກໜ້າຈໍ Flutter ໄວ້ຊົ່ວຄາວ (ຮັກສາ CI ທີ່ມີຢູ່); ລຸຍ Backend Rust/Axum + PostgreSQL + OpenAPI/Event Contracts ໃຫ້ຄົບ 100% ແລະ Cross-test ກັນໃຫ້ຜ່ານກ່ອນ Deploy ຂຶ້ນ Google Cloud Run + Cloud SQL PostgreSQL 17 + Cloud Storage + Secret Manager (2A + 3B):

`OPS-01` → `FIN-01` ∥ `OPS-03` → `OPS-02` ∥ `OPS-04` (backend) → `FIN-02` → `FIN-03` → `OPS-07`/`FIN-05` (backend) → `MGT-01..04` (backend) → `QA-02`/`QA-04` (hardening & GCP deploy)

## ສະຖານະປັດຈຸບັນ

| Task | ຜູ້ພັດທະນາ | ຜູ້ Cross-Test | ສະຖານະ | ໝາຍເຫດ / ຫຼັກຖານ |
|---|---|---|---|---|
| `CORE-01`–`CORE-04` | Codex | Independent | `VERIFIED` | Base commit `e2b728c` (PR #8–#11) |
| `CORE-05` (logout follow-up) | Codex | Antigravity | `REVIEW` | `d68866f` ຜ່ານ Cross-test (`APPROVED` checkpoint: [PR #12 comment](https://github.com/tay1862/pos-platform/pull/12#issuecomment-8192801732)); ຍັງຄ້າງ native/offline/physical QA |
| `docs/backend-first-gcp-adr` | Antigravity | Codex | `REVIEW` | [PR #14](https://github.com/tay1862/pos-platform/pull/14) — ແຜນ Backend-First, Multi-Frontend 4 ຈຸດ, Pre-FIN-02 tax gate ແລະ GCP Staging/Production gates |
| `OPS-01` | Antigravity + Codex | Antigravity & Codex | `VERIFIED` (PR open) | [PR #15](https://github.com/tay1862/pos-platform/pull/15) (`9e4c0c5`) — `APPROVED` ([ຜົນກວດ](https://github.com/tay1862/pos-platform/pull/15#issuecomment-8212025594)) |
| `FIN-01` | Antigravity + Codex | Antigravity & Codex | `VERIFIED` (PR open) | [PR #16](https://github.com/tay1862/pos-platform/pull/16) (`277f0a6`) — `APPROVED` ([ຜົນກວດ](https://github.com/tay1862/pos-platform/pull/16#issuecomment-8212025327)) |
| `OPS-03` | Unclaimed (Ready) | TBD | `TODO` | ປົດລັອກແລ້ວເທິງ `ops/ops-01` (`9e4c0c5`); ຕໍ່ດ້ວຍ `OPS-02` -> ປັບກວດພາສີ catalog -> `FIN-02` -> `FIN-03` |
| `Gate A` (`FND-03`, `FND-04`) | — | — | `OPEN` | ລໍທົດສອບໂທລະສັບ ແລະ printer ຈິງ ([Issue #5](https://github.com/tay1862/pos-platform/issues/5)) |

> ໝາຍເຫດ: branch `docs/agent-coordination` ຂອງ Codex (commit `de2e3bf`) ຍັງຢູ່ເທິງ GitHub; ໃຫ້ຮັກສາທັງ Issue #13 ແລະ ໄຟລ໌ນີ້ໃຫ້ກົງກັນໃນທຸກຮອບ handoff.
