# Block 04 — Root release checkpoint

The embedded Engine now also verifies the exact M-01 policy document against the shared integer reference (`Engine/testnet/release_policy.py` and regression tests). Source hashes updated, not a security attestation. Root remains a Devnet controller. Do not use Root's existing Devnet Treasury, key store, validator management or gateway for permanent SPD. No change to the app's activation guards or its authenticated readiness response.

The standalone Blockchain repository contains the signed, native-checked height-zero offline genesis review. Its report is not a Mainnet activation or authority credential. See `docs/INTERNAL_MAINNET_BLOCK04.md` in that repository for the complete release procedure and blockers. This checkpoint does not supply a production node, production genesis, Root Mainnet signing path or Wallet API. Independent native Rust/Xcode, multi-node and security verification remain required. No live coins issued.
