# Embedded Engine baseline hotfix — 2026-12-11

The embedded Engine has a distinct older baseline from the standalone chain.
Its independent gate fails on four new monetary/security modules and the
Root-specific domain guard test; ledger.rs and storage.rs also changed. This
patch preserves the historical manifest, explicitly classifies those seven
paths, updates the gate's own hash, and preserves all other legacy digests.
The separate Engine snapshot also pins all changed and added files. No Rust
runtime, Swift UI, genesis, balances or activation rules are changed. Full
native build remains to be verified on CI.
