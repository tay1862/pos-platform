# B03 product detail read recovery

Status: REVIEW. Isolated from exact green PR #118
(`b52edad2150866b65ac78bf0ee68143ece726121`).

On retry, a product detail or a reference-name reader could fail before
the next FutureBuilder subscribed. Both reads now handle synchronous
throws and rejected futures at the read boundary. The detail error state,
reference ID fallback, independent retries and existing keyed lifecycle
are preserved. No contract or mutation changes.

The widget tests drain microtasks before the retry frame and require no
escaped error, visible failure/ID fallback and eventual recovery. The
product test covers both a synchronous throw and a rejected future. The
reference test proves retry isolation from the other reference and the
product read. Exact hosted Flutter and browser results are recorded in
Issue #13. Local Git diff checks ran; no physical test evidence is claimed.
