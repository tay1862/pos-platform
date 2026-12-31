# Product scope predicate planning — review candidate

PR66 category cursor index and fixed bound filters improved 5k broad page local p95 from 2,005 ms to 30 ms while selective substring remained about 2 seconds. This experiment factors the logically invariant tenant authorization for the existing tenant-scoped products row policy into a single statement-level selected-tenant result, then compares each product tenant with that result. The same unchanged authoritative current-scope function performs the membership, account, tenant and store checks. A missing/invalid or unauthorized context produces no authorized tenant and no rows. All current roles, grants, FORCED RLS, other policies, and the original mutation WITH CHECK remain unchanged. No privileged bypass, application-side bypass or cache across statements.

The original predicate itself requires equality with the validated current tenant; the new statement-invariant projection must be logically equivalent. On the disposable current CORE04 database, compare actual scoped runtime product IDs against the original predicate for known normal Owner, Staff and Kitchen fixture contexts, selected first/second branches and absent selection; compare the mutation check before/after migration. Existing functional catalog and permission suites remain required. Independently review the equivalence before any publication; if not demonstrated, reject this experiment rather than trade scope correctness for speed.

Use the same opt-in 157 and 5,000 synthetic local benchmark. No production/device/network latency, actual data, changed authorization semantics, or release approval. ## Actual local retest

| Rows/query | PR66 p50/p95 ms | This final candidate p50/p95 ms |
|---|---:|---:|
| 157 broad | 14.93 / 17.04 | 12.30 / 34.61 |
| 157 selective | 54.70 / 65.07 | 8.52 / 10.10 |
| 5,000 broad | 20.58 / 30.34 | 17.87 / 31.16 |
| 5,000 selective | 1672.30 / 2002.19 | 16.80 / 19.19 |

The earlier initial scope-plan run gave 5k broad p95 37.78 ms and selective 18.36 ms; the final fresh run above includes the added no-scope/inactive fixture regression. Thus the remaining selective local performance bottleneck improved materially (approx 104× vs PR66, 93× vs PR65), broad 5k remains fast, and the 157 broad p95 varies between runs. This is a local sequential comparison, not a production performance guarantee.

Independent static review confirmed the logical equivalence and recommended explicit absent-entire-scope and inactive Staff cases. Added those cases; final actual native comparison returned identical exact runtime product IDs versus original authoritative predicate across selected Owner both branches, Staff both branches, Kitchen, unselected Owner/Staff, absent entire context, inactive Staff. Empty results verified for absent/inactive and unselected Staff, original mutation WITH CHECK unchanged. No change to role grants or other policies.

Final actual locked Rust52/15 ignored, strict fmt/all-target Clippy, pinned OpenAPI/event contracts PASS. Fresh five PostgreSQL17.12 suites all PASS: CORE01 baseline clean/upgrade/restore, CORE02 5/5, CORE03 4/4, CORE04 3/3 including predicate equivalence, benchmark, current full restore and configured original/restored API/worker, OPS1/1. Static reviewer found no confirmed concern after the added parity cases. Hosted/external review of this exact candidate pending; actual field latency and all release gates remain separate.
