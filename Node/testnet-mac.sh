#!/bin/bash
# Isolated local testnet acceptance; does not touch Root's configured network.
set -euo pipefail
umask 077
REPO="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == Darwin ]] || { echo 'Run on your Mac (CI can use Engine/testnet/acceptance.py directly).'; exit 1; }
command -v cargo >/dev/null || { echo 'Install Rust first (brew install rust).'; exit 1; }
BASE="$HOME/Library/Application Support/SpyderRoot/acceptance"
mkdir -p "$BASE"; chmod 700 "$BASE"
PYTHON_BIN=""
for candidate in python3.12 python3.13 python3.14 python3.11 python3; do
  if command -v "$candidate" >/dev/null && "$candidate" -c 'import sys; assert sys.version_info >= (3,11)' 2>/dev/null; then PYTHON_BIN="$(command -v "$candidate")"; break; fi
done
[[ -n "$PYTHON_BIN" ]] || { echo 'Install Python 3.11+ first.'; exit 1; }
"$PYTHON_BIN" -m venv "$BASE/venv"
PY="$BASE/venv/bin/python"
"$PY" -m pip install -r "$REPO/Node/requirements.txt" -r "$REPO/Engine/gateway/requirements-ci.txt"
"$PY" "$REPO/ci/verify.py"
"$PY" "$REPO/Engine/tools/block1_release_gate.py"
"$PY" -m unittest discover -s "$REPO/Node/tests" -v
"$PY" -m unittest discover -s "$REPO/Engine/testnet/tests" -v
cargo build --manifest-path "$REPO/Engine/Cargo.toml" --locked --release --bin spider-validator --bin spider-root-validate
RUN="$BASE/run-$(date +%Y%m%d-%H%M%S)-$$"
PORT="${SPIDER_GATE_PORT:-28600}"
echo "Local testnet acceptance directory: $RUN"
"$PY" "$REPO/Engine/testnet/acceptance.py" --directory "$RUN" --base-port "$PORT" --timeout 180
"$PY" - "$RUN/acceptance.json" <<'PY'
import json,sys
report=json.load(open(sys.argv[1]))
assert report.get('pass') is True and report.get('real_assets') is False
print('PASS isolated local testnet — not public mainnet or production readiness')
PY
