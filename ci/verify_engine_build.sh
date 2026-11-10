#!/usr/bin/env bash
# Run before installing/upgrading the local Spyder devnet engine.
# A failure must block installation; do not disable tests or bypass finality gates.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
python3 "$REPO/ci/verify_engine_snapshot.py"
(cd "$REPO/Engine" && python3 tools/block1_release_gate.py)
command -v cargo >/dev/null || { echo 'ERROR: install stable Rust/Cargo before validating the engine.' >&2; exit 1; }
(cd "$REPO/Engine" && cargo fmt --all -- --check)
(cd "$REPO/Engine" && cargo check --locked --all-targets)
(cd "$REPO/Engine" && RUST_TEST_THREADS=1 cargo test --locked --all-targets -- --test-threads=1)
(cd "$REPO/Engine" && cargo clippy --locked --all-targets -- -D warnings)
