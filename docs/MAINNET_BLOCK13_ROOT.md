# Block 13 — Root & Wallet preparation

Root remains pinned to the existing Devnet. `/admin/status` exposes an additive
schema-1 `mainnet_readiness` contract: the M-01 policy amounts are strings,
`live_issued_atomic` and the Mainnet chain ID are null, live wallet and transfer
capabilities are false. This is a release capability status, not consensus
health. Old clients can ignore the additional fields; new clients recognize
old blocked status but do not infer Wallet availability from missing fields.
Unexpected enabled flags or monetary-policy values invalidate the contract.
The Root network panel lists unresolved gates, separately labels planned
Genesis and actual unavailable issuance, and retains the existing Devnet
controls and offline issuance review. No Mainnet activation, transfer, key
migration, or reset route has been introduced.

The bundled gateway has an authenticated local `/v1/network-capabilities`
route. The gateway remains Devnet only and is installed by the existing Mac
runtime installer. The two changed gateway source/test hashes have been
reviewed and updated in the Engine snapshot; the Rust Engine has NOT been
synced to the unverified Block 12/13 upstream. Do not replace the entire
Engine folder blindly. Apply the corresponding Blockchain patch, wait for
CI to format and verify it, then compare the approved Engine snapshot.

The Root archive contains the previous Block 11 baseline fix as well as
Block 13, for the provided Root repository. The Xcode builds and XCTest
must still run on macOS. The separate Spyder Wallet mobile repository was
not provided; no native Wallet UI or live Mainnet API is claimed here.
