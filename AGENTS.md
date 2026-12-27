# POS Platform Engineering Instructions
Read docs/blueprint/POS_Master_Blueprint_v1.0.md before work.
Follow approved requirements and ADRs; report conflicts before changing rules.
Exactly OWNER, STAFF, KITCHEN. Named tickets only; no floor plan.
Dynamic production stations and menu routing; no finance in Kitchen.
Owner-only split, full void and refund; started cancellation needs owner approval.
Use one Flutter mobile app, Flutter Web, Rust/Axum, PostgreSQL, SQLite/Drift.
REST commands, committed cursor stream, durable outbox; WSS is notification.
Server-side tenant/store/role authorization for every protected operation.
Checked integer LAK, stable IDs, atomic transaction, idempotent retries.
Never modify committed financial records or silently discard local drafts.
Use shared design tokens, Lao-first localization and all UI states.
Do not expose secrets, production data or real credentials in logs or tests.
Implement one assigned task; verify dependencies and contract compatibility.
Write tests with code; record exact commands, actual results, changed files and commit.
Include UI screenshots and actual physical printer/device evidence where required.
Never report a mock, skipped test or unexecuted benchmark as verified.
Use synthetic data in development/staging; no real-money testing.
No destructive changes or production release without explicit owner approval.
Maintain backup, recovery and migration plans; preserve audit history.
