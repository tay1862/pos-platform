# B03 connected product detail clarity

Base exact PR95 c26bc9a7a442d7e0909f28d61fed3a040deea75d/tree a2a5545c26364ef07bde917556b5ce2793f6f333, hosted Foundation, image and actual browser 6/6. B03 requires separate base price, branch price and archive/availability. This slice renders the actual existing branch price source separately from its numeric effective price: null uses base; an equal-value or zero override is still an override. No price calculation or writer changes.

A failed category or modifier name lookup continues to show its existing ID fallback and offers a localized, independently retryable name lookup, so a temporary read error does not require leaving the product. No new endpoint, scope, network policy or shared authority change. Existing product/detail and workspace lifecycle remain unchanged.

Widget tests cover zero, equal and absent override, and two independent reference failures then retries without refetching the product or the other reference. The existing compiled browser rehearsal adds base source before branch edit, actual override source during the existing confirmed override, and restored base source after reset. All previous assertions are retained; no mutating request during detail inspection. Synthetic data only; hosted evidence pending.

Local checks: pinned Dart 3.14.4 formatter 2 files/0 changes (standalone Flutter lint package unavailable), Node syntax and diff PASS. Full Flutter analysis/widgets and browser not run locally.
