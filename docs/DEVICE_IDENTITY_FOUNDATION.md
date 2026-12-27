# Device cryptographic identity foundation

## Implemented in this stage

- Each local installation can create a persistent X25519 key pair for key agreement and an Ed25519 key pair for signing.
- Private seeds are stored as one record through the existing `SecureValueStore` abstraction. The public identity object and `toPublicJson()` expose only public keys and metadata.
- Reload validates the stored format, device UUID, key lengths and that both public keys are derived from the stored private seeds. Malformed or mismatched state fails closed; it is never silently regenerated.
- X25519 shared secrets are expanded with HKDF-SHA-256 into 256-bit wrapping keys.
- Key derivation is domain-separated by workspace ID, invitation ID and the sorted pair of participant public keys. The two peers therefore derive the same key while different workspaces, invitations or peer pairs derive different keys.
- Ed25519 signing and public-key verification primitives are available.
- Temporary in-memory key-pair objects are destroyed after key extraction, signing or key agreement.

## Security limits

- This is a cryptographic primitive and local identity-storage foundation, **not** a completed invitation or family-sharing protocol.
- The current `SecureValueStore` adapter uses the platform secure-storage plugin. The app does not yet attest that these Curve25519 private seeds are hardware-backed or non-exportable on a particular device. The identity explicitly reports `platform_secure_storage_unverified`; do not describe this as hardware-backed protection.
- The private seeds are extractable by the app process when signing or deriving a shared secret. A compromised/rooted device or instrumented app process may expose them.
- The remote public key must be authenticated out of band (for example, a verified QR fingerprint). X25519 alone does not authenticate the other person and is vulnerable to man-in-the-middle substitution if public keys are not verified.
- The derived key is not yet used to wrap a workspace key. No invitations, QR acceptance, key envelopes, Drive permission changes, member revocation, key rotation or sync are enabled.
- The existing device UUID remains local metadata. The new cryptographic identity must be bound to that ID during a future migration, and duplicate/ambiguous identities must fail closed.

## Required next gates

1. Pass automated tests for key persistence, integrity, cross-device shared-key agreement, domain separation, signature verification and malformed input.
2. Verify the secure-storage implementation on physical Android devices, including backup/restore, uninstall/reinstall and Android Keystore invalidation behavior. Record whether key protection is hardware-backed where the platform can prove it.
3. Bind the public keys to the existing `workspace_devices` record with a one-time, integrity-checked migration. Do not silently replace a previously registered identity.
4. Define a versioned invitation and workspace-key envelope protocol with QR fingerprint verification, replay protection, explicit acceptance and device signatures.
5. Only then implement Google Drive membership and revocation/key rotation. Family workspace activation remains blocked until all data-access paths and revocation tests pass.
