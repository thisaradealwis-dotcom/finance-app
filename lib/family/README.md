# Family module

Owns local device pairing, device identity, encrypted device-to-device transfer, record ownership, permissions, approval queues and conflict handling.

Existing workspace prototypes are currently under `lib/workspaces/` and are to be assessed and relocated selectively. No backend, cloud relay or internet-dependent sync is permitted. Bluetooth is the initial transport; any later transport must remain direct device-to-device. Migration is pending.
