# CORE-05 Owner sign-in and branch selection

The [Master Blueprint §§4, 5.2 and 12.2](../blueprint/POS_Master_Blueprint_v1.0.md) requires passkey authentication and current branch scope. The connected Back Office uses the configured HTTPS origin to reach the existing Owner API. The browser performs WebAuthn registration and assertion. The server issues the host-only HttpOnly session cookies. The client keeps only single-use ceremony handles in memory.

An authenticated Owner without a selected store can read `GET /v1/stores`. Migration 023 retrieves active Owner assignments and returns the tenant and branch names through the dedicated Owner adapter. The list uses tenant and store IDs as a stable cursor. Store selection still passes through `POST /v1/auth/select-store` and validates the current user and assignment there. The interface opens the workspace only after the server confirms the branch.

The connected build uses `POS_OWNER_LIVE=true` and the Back Office and API share an HTTPS origin. The existing gallery build remains available for design and synthetic workflows. CI compiles both entry points. The established browser session and native Staff/Kitchen session remain separate. A native Owner session requires an approved integration with the existing passkey and HTTPS origin controls.
