# Family Workspace invitations and QR pairing

## What is implemented in this branch

- Workspace role and account-visibility policy prototypes.
- A cryptographically random 256-bit invite token generator.
- SHA-256 token digest generation; the raw token is not intended for local persistence.
- Strict parsing of the Finance App invitation URI.
- Reusable QR rendering and camera-scanning widgets. Scanning returns a token only; it does not accept an invitation or grant access.
- Android camera permission is limited to the scanner feature. Release builds must continue to omit INTERNET permission.

## Not yet a working cross-device invitation

The app currently has no authenticated family identity provider, invitation API, or encrypted remote workspace synchronisation service. A token generated on one phone cannot be validated on another phone until a trusted service stores its digest and enforces expiry, single use, revocation, role and account scope. Do not expose a locally generated token as a live invitation.

## Required service contract

1. Require a verified account identity for every invite creation and acceptance.
2. Store only SHA-256 token digests, never raw invitation tokens.
3. Generate tokens with at least 256 bits of cryptographic randomness.
4. Default expiry is 24 hours; enforce expiry server-side and permit revocation.
5. Make invitations single-use. Acceptance must be atomic and bound to the authenticated recipient principal.
6. Store the granted role and selected account IDs server-side; ignore role/scope claims supplied by the QR payload.
7. Require explicit confirmation on the receiving device before membership is created.
8. Store financial records remotely only as client-side encrypted ciphertext. Never upload plaintext financial records, database keys, OTPs or passwords.
9. On member revocation, remove the member's future access and rotate the workspace encryption key. Explain that previously downloaded plaintext cannot be remotely erased.
10. Apply membership and account-level authorisation on every server operation, not only in the UI.

## User journey

Owner creates a shared workspace -> selects role and account access -> invitation service issues a one-time token -> app displays QR and shareable URI -> recipient scans -> app authenticates recipient -> server previews the invitation -> recipient explicitly accepts -> server adds membership and wraps the workspace key for that member -> encrypted sync begins.

## Release gate

Do not enable the Family QR actions in the production navigation until the authentication provider, invitation service, key-wrapping protocol, encrypted sync, revocation and multi-device tests are implemented and reviewed. The widgets in this branch are integration components, not evidence that family sharing is operational.
