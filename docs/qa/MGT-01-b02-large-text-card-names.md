# B02 product card names at enlarged Lao text

Status: REVIEW. Isolated from exact green PR #126
(`b060759643c05b358f63c4d5236c9d811628d9e0`) for Blueprint B02 and UX-02.

Only cards in enlarged-text mode let product names wrap past two lines.
The default compact cards and desktop table keep their two-line labels.
Existing product detail taps, SKUs, and Catalog query handling use the
same paths.

The widget tests load the bundled Lao font at 320 and 390 dp / 200%.
Two valid names differ at the suffix. A reference two-line paragraph
clips at the actual card label width, while the rendered label fits its
full intrinsic height. Tapping the second name must open the expected
product, and closing the detail must restore the list, SKUs, and active
search without another list read.

Local validation used `git diff --check`. Local Flutter was unavailable;
exact hosted results are recorded in Issue #13. Physical hardware and
OS accessibility checks were not run for this slice.
