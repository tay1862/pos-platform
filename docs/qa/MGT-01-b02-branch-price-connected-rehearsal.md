# B02 connected branch-price rehearsal

Test-only follow-up to exact PR84 `320ad523535d03ed12e9a9e533f5b4c43ad2f430` (Flutter 38/38; Foundation 52907818085 4/4), incorporating the exact successful PR83 browser fixture `a66500677a1e73a064931cac208cd91644673ccf`. Hosted 52908220955/job 163799088090 explicitly passed real compiled business/branch selection, B02 selected-product availability write and B03 read-only detail/return against disposable PostgreSQL.

The new ordinary UI sequence selects the sold-out synthetic product, enters a whole-kip branch override, checks that nothing is written before confirmation and verifies the real API's stored override, version, retained shared price/availability and untouched second product. It observes refresh and visible 25,000 kip, selects again, confirms reset to shared base price, observes the next version and null override (availability retained), untouched second product, refresh and visible 20,000 kip. Exactly two successful bulk mutations are expected in the price phase. No app, auth, backend or payment changes; no real restaurant records. Other branch isolation was previously covered by CORE04; this browser rehearsal does not claim additional branch isolation or field/production evidence.

Hosted evidence remains NOT_RUN on the exact new candidate until its real run completes. This does not complete MGT-01 or authorize deployment.
