# Owner account recovery

## Set up recovery

After creating the first passkey, complete an Owner sign-in. From that browser session, request an offline recovery code within five minutes. Keep the single-use code offline or in the Owner's password manager. Regenerating it revokes the previous code. The verified mailbox receives a separate proof only when recovery starts with the current code.

## Restore access

1. On the configured HTTPS origin, enter the account email and current offline recovery code. The response gives the recovery handle. If delivery is delayed, confirm the verified mailbox is available and retry after checking rate limits and relay delivery by request ID.
2. Use the mailbox proof while it is valid to create the WebAuthn registration challenge. Enroll a replacement passkey and enter a new password in the completion step.
3. Save the replacement offline code and sign in again with the new factors. The previous password, passkey, recovery code and active web sessions lose authority. Existing business memberships are preserved.

Mailbox ownership alone cannot replace an Owner's passkey. If both the offline code and normal sign-in are unavailable, escalate through the Owner-approved incident process. Preserve account records and audit history. Tenant-level Owner invitation and last-Owner membership protections have their own implementation and acceptance tasks.

## Recover an employee PIN

Sign in with the Owner password and passkey, then select the employee's store. Reset the employee's PIN while the sign-in is recent. For an employee assigned across active branches, the Owner needs access to each of those branches. Retry an interrupted reset with the original command ID.

Issue a fresh one-time activation code and give it directly to the intended employee. The employee enters the activation code and chooses a new PIN on their device. Previous codes and sessions lose authority at the next online check. Preserve pending work for the application's later supervised recovery procedure.

## Verify an incident drill

Use a synthetic account and capture the build commit, request IDs, timing, passkey and relay outcome, and the result of repeating a used proof. Verify that old access and refresh credentials fail, the replacement sign-in succeeds, store memberships match the starting account, and the audit includes exactly one recovery-completed record. Keep passwords, codes, cookie values and actual customer data out of the record.

The development suite uses PostgreSQL, an in-process mail adapter and a software authenticator. Before live traffic, configure the authorized relay and trusted edge, exercise the browser on the approved origin and document credential expiry cleanup. [CORE-02 QA](../qa/CORE-02.md)
