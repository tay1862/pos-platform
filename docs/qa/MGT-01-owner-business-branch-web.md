# Owner web business/branch selector — compatibility checkpoint

This checkpoint unblocks the documented MGT-01 B02 product table; it does not implement the table or complete CORE-05. Base development source PR73 `f652af3c46e58cb474470191d0c4d4a00f11ca13`; existing independently reviewed Owner web shell is taken from PR12 `d68866f92da997d7d27470e555a9e9c4a9d12387`. The gallery remains the default build; the existing `POS_OWNER_LIVE=true` flag chooses the connected shell. The existing actual same-origin transport, Owner verification, storage, passkey, session, branch selection and logout methods are preserved. No server contracts, role or permissions changed. Native mobile CORE-05 is not integrated here.

The current backend has two read-only discovery endpoints: `/v1/tenants` and `/v1/stores?tenant_id=...`. Both use `after` (single UUID), `limit`, `data.items` and `data.next_after`; rows have `id` and `name`. The old web shell used an unscoped branch list and two-part cursor. The new UI has explicit business choice, bounded paged branch choice, reset on business switch and separate empty/loading/error states. The selected branch is still passed to the existing branch-selection operation; no local scope grants are created. No business creation, catalog UI, offline grants, deployment or actual-user use is introduced.

The existing synthetic widget fixtures retain their previous sign-in, selected-branch check and session lifecycle assertions. New synthetic tests cover business pagination, switching businesses without displaying the former list, endpoint query and current response fields, empty pages and stale response format rejection. The direct Dart synthetic adapter smoke passed with pinned Dart 3.14.4; it is not a live API or physical proof.

## Executed local evidence (31 Dec, 11:25 Laos)

| Command | Actual result |
| --- | --- |
| Pinned Flutter 3.50.4 / Dart 3.14.4 | SDK version confirmed |
| `flutter pub get --enforce-lockfile` | PASS, unchanged committed lockfile |
| `dart format lib test` | PASS final format check (9 files, 0 changed) |
| `flutter analyze --no-pub` | First result: two stylistic null-aware collection infos. Corrected; final: no issues. |
| `flutter test --no-pub` | PASS 10/10 (2 adapter, 7 Owner widgets including business and branch paging, 1 gallery) |
| `flutter build web --release --no-pub --no-web-resources-cdn --dart-define=POS_OWNER_LIVE=true --output=/tmp/pos-owner-live` | PASS, including Wasm dry-run |

The exact connected web compile step from PR12 is restored in Foundation CI. The new browser client uses the real current route names and existing transport, but the above tests use synthetic fixtures. Real backend-driven browser E2E and live field tests are NOT_RUN on this candidate; independent review and exact hosted CI remain pending. The backend is unchanged and receives no new claim of release readiness. The B02 table remains unimplemented. CORE05 stays REVIEW; MGT01 stays IN_PROGRESS.
