# B05 configured route filters at enlarged Lao text

Status: REVIEW. Ordinary read-only UI follow-up to exact green PR128
`5a2e31a772003614972541253b7e400d03d2d8e2` for B05 and UX-02.

Destination names originate from the selected-branch saved configuration;
valid station names can be up to 120 characters. The existing fixed-height
filter dropdowns used ellipsis even at enlarged text. The existing large-text
threshold now allows wrapping and variable-height rows with a 48 dp minimum.
Normal compact dropdowns and the local type/destination filter, pagination,
route values, existing read scope and lazy names remain unchanged.

A focused widget regression uses the bundled Lao font at 320 dp/200%,
two similar station names, real existing route projection from a synthetic
fixture, menu/selected text intrinsic height and distinct station filter ID.
It asserts the expected route row, one read and no target-name read.
Pinned Dart format and Git diff checks PASS; full local Flutter NOT_RUN,
exact hosted validation pending. Physical device/OS accessibility NOT_RUN;
no full UX-02, station lifecycle, or production claim.
