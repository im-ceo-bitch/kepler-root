# Block 18 — Root ceremony handoff

The Blockchain Block 18 release adds a native offline preview and signed-funded
height-zero ceremony. Root remains a Devnet controller, not a Mainnet signer.
The pinned embedded Engine is unchanged. Do not install a new unreviewed Engine
snapshot to silence parity failures. Use `python3 ci/compare_mainnet_engine.py
<extracted-blockchain>` and review the differences after the exact native
Blockchain revision passes CI. Follow `docs/MAINNET_BLOCK17_ROOT.md` for the
existing signed-funded local account review. Use only the independently pinned
Blockchain verifier and the signed terms/height-zero checkpoint accepted by the
Block 18 ceremony, then verify each requested account locally. Never display the
ceremony's planned genesis or review balance as live issuance or spendable SPD.

The ceremony does not start nodes or enable Mainnet transfer, Treasury release,
remote key import or a production wallet. Complete live consensus integration,
Engine synchronization, Xcode builds and independent multi-host acceptance
before changing these guards. No changes to existing Devnet keys or balances.
