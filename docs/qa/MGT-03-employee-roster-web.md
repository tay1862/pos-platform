# MGT-03 B06 selected-branch employee roster

In the connected Owner Back Office, select a branch, then open **Branch management → Employees**. The page reads `GET /v1/employees?limit=25`, then adds the returned UUID as `after` for the next page. Previous, First page, Refresh, and Retry use the same bounded read. The server derives the tenant and branch from the existing selected Owner session.

The roster displays the employee's display name, Staff or Kitchen role, membership status (Active, Inactive or Revoked), and version. The backend returns the membership status. Confirm active branch assignments and operational permissions independently before making access decisions. Membership IDs validate cursor ordering and are omitted from the rows presented to the Owner. There are no roster mutations. Leaving the section discards the roster view, including pending display interest.

The widget fixtures are synthetic. Compiled browser coverage is a separate QA slice. MGT-03 remains IN_PROGRESS.
