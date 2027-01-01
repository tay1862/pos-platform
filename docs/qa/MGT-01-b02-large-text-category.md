# B02 Category selector at enlarged Lao text

Status: REVIEW. Isolated from exact green PR #123
(`6a883e95b0ae7018e73377c8354c923c7261d103`) for Blueprint B02 and UX-02.

The Category picker uses the available bounded form width and wrapping
labels at the existing large-text breakpoint. Menu rows and the closed
selection can grow to fit the label, with a 48 dp minimum target. The
normal-scale compact picker, other filters, and Catalog query contract
retain their existing behavior.

Widget regressions exercise Lao at 200% and 320/390 dp with the bundled
font and two distinct category names with a common prefix. They check
both menu labels, target sizes, the full selected label, and the exact
category ID in the next first-page query.

Local validation used `git diff --check`. Flutter is unavailable locally;
exact hosted test results are recorded in Issue #13. Physical devices,
Safari and OS accessibility are outside this check.
