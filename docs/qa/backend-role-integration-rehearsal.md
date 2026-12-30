# Backend role lifecycle integration rehearsal — REVIEW candidate

Parents PR30 b3debae103220033161fe7bcc7fcfcc9f79c0c6a and PR26 latest c3495c66f3f1ec47ac729c292dde6d38b62ed25f. Only EmployeeEdit optional role and route description change in existing semantic 65 paths/136 schemas; retain separate register and production station routes. No main merge/deployment.

Actual fresh PostgreSQL17.12 CORE04 3/3 retains employee creation/disable, branch permissions, register/device binding and atomic bulk product patches. Role lifecycle regression includes existing disabled Staff/Kitchen transitions, current station assignments block role change until explicitly removed, inherited grants block change, no Owner escalation, retained identity/history, fresh enrollment has new role. Combined OPS1/1 checkout including branch price and immutable receipt checks. CORE01 69-table migration/rollback/restore; Rust38 ordinary (14 database-specific ignored in ordinary run), strict fmt/clippy and OpenAPI/events20/39 passed. Initial merged test compilation moved shared authorization instance; corrected clone in test router and fresh rerun.

Raw log hashes: CORE04 958759efb4c533c5901354bb81949de71c1da1ed57ced21683c3d3f79cf59c60; OPS 7125099dea3422779b37ca5b0fc8a43803fa894ff5de10558db9f5ad15384f34.

FIN02 REVIEW; MGT01/MGT03 IN_PROGRESS. No actual user role changes, no real payment/printing, no production. Independent review and exact hosted CI pending.
