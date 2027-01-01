# B02 enlarged Lao checkbox rows

Status: REVIEW. Widget-only follow-up to exact green PR #127
(`f9671ea624f1ed121f2e4981e4adbe8e72e20c07`) for B02 and UX-02.

The existing enlarged-name case uses the detail reader without bulk
selection. This regression uses the existing synthetic availability and
detail capabilities together, the bundled Lao font, a 320 dp viewport
at 200% text, and the Owner shell's content insets. Two similar long
names must fit beside their checkboxes. Selecting one checkbox updates
only that row and the count. Tapping the other product name opens its
detail, and Back restores both SKUs with the existing cleared selection
and no new list read. The fake receives zero write commands.

Local validation used `git diff --check`. Flutter is unavailable locally.
Exact hosted results are recorded in Issue #13. No runtime source,
physical-device, or production changes.
