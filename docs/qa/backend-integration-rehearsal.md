# Combined backend integration rehearsal — REVIEW only

This disposable draft branch combines the exact reviewed-candidate trees, not approvals:

- PR #19 tax alignment: `33ee59c5d70f7b2368dea329e027c464dc299456` (includes OPS-02 and FIN-01)
- PR #21 packaging: `b59fee7dc0e094f28814b5b6ba1fb7bf389320bd` (includes API readiness PR #20)
- Common ancestor: `dc840c65ab4195c18ab96017ae72cd183192c1e6` (OPS-03)

Git merged without conflicts; both CORE-04 regression groups are retained. No manual product-code changes, no migration number changes, no main merge, no acceptance promotion. Local staged diff check and smoke shell syntax pass. Exact combined source must pass hosted Foundation and Docker smoke workflows; those runs were not performed locally. Earlier separate CI results do not establish combined success.

This branch is solely to catch integration problems while independent reviews are pending. Do not start FIN-02 from this candidate before its prerequisites are accepted. No service provisioning, production release, real sales, hardware or SMTP delivery.

## Independent review and corrected integration checkpoint

Original exact integration source 7d21df42353a256ec0c864bfb0bc1aed871fbf97 passed [Foundation CI 52798285902](https://github.com/tay1862/pos-platform/actions/runs/52798285902) and [Docker smoke 52798285808](https://github.com/tay1862/pos-platform/actions/runs/52798285808), but [independent cross-test](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8230213077) withheld acceptance due to the tax audit false-clean defect. Merged exact correction c6b03fce53a9b65f9b1b868b6640c6903d1081ec without conflicts, preserving original parents and approved readiness/packaging runtime source. Local correction minimal PostgreSQL 17.12 fixture passed authorized count and restricted fail-closed checks. New combined hosted CI and independent retest pending; not staging or production acceptance.
