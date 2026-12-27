# Device identity cryptographic verification

## Scope

This stage verifies the existing per-installation X25519 key-agreement and Ed25519 signing foundation. It does not implement an invitation protocol, remote device authentication, workspace-key storage, or cloud synchronization.

## Automated checks

The device identity test suite verifies:

- Identity creation is stable for the same installation/device ID.
- Public identity export contains public keys and no private seed fields.
- A stored identity cannot be silently reused for another device ID.
- Malformed persisted JSON is rejected without replacing the stored value.
- Persisted X25519 public-key substitution is detected by deriving the public key from the private seed; the tampered record is not repaired or overwritten.
- Two devices derive the same 256-bit wrapping key for the same peer pair, workspace and invitation context.
- Changing the workspace or invitation context produces a different derived key.
- Ed25519 signatures verify only for the signed message.
- Signing is bound to the enrolled device ID.
- Malformed public keys, signatures and missing local identities fail closed.

## Security boundaries

- The private seeds are persisted through the existing `SecureValueStore` abstraction. The current Android adapter uses the secure-storage plugin, but hardware-backed Android Keystore protection has not been verified on physical devices.
- A valid signature proves possession of the corresponding private key. It does not prove who owns that key. Remote public keys still require an authenticated, out-of-band fingerprint comparison before use.
- X25519 plus HKDF derives a context-bound wrapping key. This stage does not encrypt or persist a workspace key.
- The device ID is an application-level identifier, not a hardware attestation.
- No member invitation, membership approval, revocation, key rotation, or Drive permission workflow is enabled by these tests.

## Release gate

Do not enable family workspaces or sync financial records until the project also has:

1. A versioned signed enrollment statement with replay-resistant challenges.
2. A human-verifiable fingerprint comparison during invitation acceptance.
3. Authenticated workspace-key wrapping and key-version enforcement.
4. Member revocation and workspace-key rotation tests.
5. Two-account Google Drive permission tests.
6. Physical-device tests covering secure-storage backup, restore and key invalidation.

CI cryptographic tests are necessary but do not replace physical-device security testing.
