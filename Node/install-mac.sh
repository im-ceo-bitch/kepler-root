#!/bin/bash
set -euo pipefail
umask 077
# Usage: bash Node/install-mac.sh PUBLIC_OWNER_KEY
[[ "$(uname -s)" == Darwin ]] || { echo 'Run this installer on your Mac.'; exit 1; }
OWNER_KEY="${1:-}"
[[ "$OWNER_KEY" =~ ^[0-9a-f]{64}$ ]] || { echo 'Pass the public owner key from Spyder Root → Подключение. Never pass the seed phrase.'; exit 1; }
command -v cargo >/dev/null || { echo 'Install Rust: brew install rust'; exit 1; }
PYTHON_BIN=""
for candidate in python3.12 python3.13 python3.14 python3.11 python3; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import sys; assert sys.version_info >= (3,11)' 2>/dev/null; then
    PYTHON_BIN="$(command -v "$candidate")"; break
  fi
done
[[ -n "$PYTHON_BIN" ]] || { echo 'Install Python: brew install python@3.12'; exit 1; }
SOURCE="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$HOME/Library/Application Support/SpyderRoot"
SERVICE_PLIST="$HOME/Library/LaunchAgents/com.spyder.root.node.plist"
assert_runtime_offline() {
# The legacy service can force-kill after six seconds. Never invoke its
# shutdown as an implicit part of replacing a live signing runtime.
"$PYTHON_BIN" - "$DEST/runtime" <<'PY_CHECK'
import os, subprocess, sys
from pathlib import Path
runtime=str(Path(sys.argv[1]).resolve())
rows=subprocess.check_output(['ps','-axo','uid=,pid=,command='],text=True).splitlines()
for row in rows:
    parts=row.strip().split(None,2)
    if len(parts)==3 and parts[0]==str(os.getuid()):
        command=parts[2]
        if runtime+'/' in command and ('/spider-validator ' in command or '/spider_wallet_gateway.py ' in command):
            raise SystemExit('Existing signing runtime is active. Stop it safely and verify exit before upgrading; no processes were stopped.')
PY_CHECK
}
assert_runtime_offline
# Full native admission before replacing an installed runtime.
bash "$SOURCE/ci/verify_engine_build.sh"
# Build before replacing an installed runtime. This does not rewrite any ledger.
cargo build --manifest-path "$SOURCE/Engine/Cargo.toml" --locked --release --bin spider-validator --bin spider-root-validate
mkdir -p "$DEST" "$DEST/logs" "$HOME/Library/LaunchAgents"
chmod 700 "$DEST" "$DEST/logs"
VENV="$DEST/venv-$(date +%Y%m%d-%H%M%S)-$$"
"$PYTHON_BIN" -m venv "$VENV"
"$VENV/bin/pip" install -r "$SOURCE/Node/requirements.txt"
"$VENV/bin/python" -m unittest discover -s "$SOURCE/Node/tests"
"$VENV/bin/python" -m unittest discover -s "$SOURCE/Engine/gateway/tests"
"$VENV/bin/python" -m unittest discover -s "$SOURCE/Engine/testnet/tests"
"$VENV/bin/python" -m unittest discover -s "$SOURCE/Engine/research/tests"
"$VENV/bin/python" -m unittest discover -s "$SOURCE/ci/tests"
"$VENV/bin/python" "$SOURCE/ci/verify.py"
# Isolated end-to-end acceptance must pass BEFORE stopping the existing network.
mkdir -p "$DEST/acceptance"
ACCEPTANCE="$(mktemp -d "$DEST/acceptance/admission-XXXXXXXX")"
"$VENV/bin/python" "$SOURCE/Engine/testnet/acceptance.py" --directory "$ACCEPTANCE/run" --binary "$SOURCE/Engine/target/release/spider-validator" --base-port 28600 --timeout 180
# Check owner compatibility before changing the running service.
"$VENV/bin/python" "$SOURCE/Node/service.py" --home "$DEST/data" --engine "$DEST/runtime/Engine" --owner-public-key "$OWNER_KEY" --init-only
RUNTIME="$DEST/runtime-candidate-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$RUNTIME/Engine/target/release" "$RUNTIME/Engine/gateway" "$RUNTIME/Engine/testnet" "$RUNTIME/Node"
cp "$SOURCE/Engine/target/release/spider-validator" "$RUNTIME/Engine/target/release/"
cp "$SOURCE/Engine/target/release/spider-root-validate" "$RUNTIME/Engine/target/release/"
cp "$SOURCE/Engine/gateway/spider_wallet_gateway.py" "$RUNTIME/Engine/gateway/"
cp "$SOURCE/Engine/testnet/local_testnet.py" "$RUNTIME/Engine/testnet/"
cp "$SOURCE/Node/service.py" "$SOURCE/Node/messenger_mac.py" "$SOURCE/Node/consensus.py" "$SOURCE/Node/notifications.py" "$SOURCE/Node/supervisor.py" "$SOURCE/Node/mainnet_readiness.py" "$SOURCE/Node/mainnet_account_review.py" "$RUNTIME/Node/"
assert_runtime_offline
if launchctl print "gui/$(id -u)/com.spyder.root.node" >/dev/null 2>&1; then
  launchctl bootout "gui/$(id -u)/com.spyder.root.node"
fi
assert_runtime_offline
if [[ -d "$DEST/data/network" ]]; then
  # No destructive recovery or automated rollback. Refuse to replace runtime
  # if the old service/ports are active or a verified backup cannot be made.
  "$VENV/bin/python" "$SOURCE/Node/backup_local.py" --home "$DEST/data" --target "$DEST/backups"
fi
# Keep old runtime for source comparison; do NOT automatically launch it or
# restore signing state after the replacement has signed anything.
if [[ -e "$DEST/runtime" ]]; then mv "$DEST/runtime" "$DEST/runtime-previous-$(date +%Y%m%d-%H%M%S)-$$"; fi
mv "$RUNTIME" "$DEST/runtime"
export ROOT_INSTALL_DEST="$DEST" ROOT_INSTALL_PLIST="$SERVICE_PLIST" ROOT_INSTALL_VENV="$VENV"
"$PYTHON_BIN" - <<'PY'
import os,plistlib
from pathlib import Path
root=Path(os.environ['ROOT_INSTALL_DEST']);p=Path(os.environ['ROOT_INSTALL_PLIST'])
value={'Label':'com.spyder.root.node','ProgramArguments':[str(Path(os.environ['ROOT_INSTALL_VENV'])/'bin/python'),str(root/'runtime/Node/service.py'),'--home',str(root/'data'),'--engine',str(root/'runtime/Engine')],
 'RunAtLoad':True,'KeepAlive':True,'ThrottleInterval':15,'ExitTimeOut':120,'AbandonProcessGroup':False,
 'StandardOutPath':str(root/'logs/service.log'),'StandardErrorPath':str(root/'logs/service-error.log'),'Umask':63}
p.write_bytes(plistlib.dumps(value));p.chmod(0o600)
PY
launchctl bootstrap "gui/$(id -u)" "$SERVICE_PLIST"
echo 'Spyder Node installed. Open Spyder Root → Подключение → http://127.0.0.1:29100'
echo 'The service starts at user login. Login after a reboot/FileVault unlock is required.'
echo 'For iPhone: publish an HTTPS Cloudflare Tunnel hostname to http://127.0.0.1:29100.'
echo 'For Wallet: a separate HTTPS hostname to http://127.0.0.1:29080 after starting the network.'
