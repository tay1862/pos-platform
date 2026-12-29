# CORE-05 physical authentication checks

Status **NOT_RUN**. Run against a dedicated synthetic environment on the owner-approved HTTPS origin. Use the exact reviewed source, the pinned toolchains and the authorized test signer. Record the full commit SHA, `git status --porcelain`, build digest, signing certificate fingerprint, device model, OS version and browser version. Use separate synthetic Staff, Kitchen and Owner profiles. Keep activation codes, PINs, passwords, tokens, email codes and cookies out of captures.

## Staff and Kitchen on Android and iOS

Build from `apps/mobile` with `--dart-define=POS_API_ORIGIN=<approved HTTPS origin>`. Use the same test signer and installation for persistence tests. Install only on approved test devices.

| Check | Expected result |
|---|---|
| Activate Staff and Kitchen with separate one-time codes | Each code binds the correct person, role, device and branch. A reused code is refused. |
| Enter a wrong PIN followed by the correct PIN | Wrong PIN leaves the app locked. Correct PIN opens the assigned workspace and records the verified scope. |
| Force-stop after successful unlock, then reopen | Activation survives through Android Keystore-backed storage or iOS Keychain. Reopening requires the PIN before viewing the workspace. |
| Lock the device, background the app and wait for idle expiration | Each lock hides the workspace. Returning requires a fresh online PIN check. |
| Disconnect networking before unlock | The current checkpoint remains locked. Record the online requirement shown to the user. |
| Disconnect after sending a refresh request, then force-stop and reopen | An indeterminate refresh cannot reopen the workspace using a stale credential. Record whether the app requires activation. |
| Sign out with the server reachable | Local access closes, restart opens activation, and the server confirms revocation. |
| Interrupt the sign-out response | Restart opens activation and the app reports an unconfirmed server outcome. Authenticate separately on the synthetic server to record the family state. |
| Revoke an active device from the synthetic Owner session | The next online request is refused, and the phone returns to its locked or activation screen. |

## Owner passkeys and branching

On supported target browsers, use the connected Back Office build with `POS_OWNER_LIVE=true` at the same HTTPS origin as the API. Record whether a real platform authenticator enrolls after the email proof and signs in after the password. Confirm only current Owner branches appear. Switch branch, leave and return to the tab, then verify that the server confirms the current branch. Check sign-out and retry after losing the response. Confirm an expired session requires password and passkey again.

The native Owner flow and device-bound offline grant remain open. Once available, test native Owner account, passkey and branch scope on both operating systems. For offline authorization, measure expiration at the granted deadline and verify that a grant stays bound to its person, device and store. Include restart, device clock changes, permission changes and protection of existing drafts. The maximum duration is eight hours under Blueprint §5.2. Attach physical observations and redacted server request IDs to [CORE-05 QA](CORE-05.md).
