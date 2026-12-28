# CORE-05 native device session

The [Master Blueprint §§4 and 5.2](../blueprint/POS_Master_Blueprint_v1.0.md) defines device activation, PIN unlock, authorized work areas and secure credential storage. The native app uses the CORE-02 HTTP operations over one configured HTTPS origin. The API provides the role, device, user, membership, branch and permission epoch.

The origin-scoped record in Android Keystore-backed storage or iOS Keychain contains the refresh token and device identity. Access credentials and PIN input live in memory. Android cloud backup and device transfer exclude the two credential preferences files. iOS uses the unlocked, this-device-only Keychain class with synchronization disabled.

On restart the app restores the device record into its locked state. Unlock rotates the refresh token, saves the new record, checks the PIN with the server and confirms current identity with `/v1/me`. The new identity must match the device, user, membership and store. The verified role selects Sales or Kitchen. A bound role or permission change takes effect on successful unlock. Backgrounding, five minutes of inactivity or the access grant's expiry locks the screen.

The initial configuration uses online unlock and has no offline verifier. Blueprint §5.2 allows offline unlock after OS-bound key, local protection and grant expiry have been verified. Real authorization-filtered projections, draft quarantine and cached workspace behavior belong to OPS-04. This session layer only reads and writes its credential record.

A build without `POS_API_ORIGIN` keeps the synthetic gallery workflow. An Android or iOS build with the configured HTTPS origin runs the native activation and unlock screens. This checkpoint covers Staff and Kitchen. Owner authentication and workspace selection use the Owner session contract in the remaining CORE-05 work.
