#!/bin/bash
set -euo pipefail
umask 077
[[ "$(uname -s)" == Darwin ]] || { echo 'Run only on the existing Mac.'; exit 1; }
HOME_DATA="$HOME/Library/Application Support/SpyderRoot/data"
# Read only the already-provisioned PUBLIC owner key. Refuse fresh installation.
[[ -f "$HOME_DATA/network/manifest.json" && -f "$HOME_DATA/owner.json" ]] || { echo 'Existing network not found; refusing to initialize.'; exit 1; }
OWNER_KEY="$(python3 - "$HOME_DATA/owner.json" <<'PY'
import json,re,sys
from pathlib import Path
p=Path(sys.argv[1]);key=json.loads(p.read_text())['public_key']
if not re.fullmatch(r'[0-9a-f]{64}',key):raise SystemExit('Invalid existing public owner key')
print(key)
PY
)"
exec bash "$(cd "$(dirname "$0")" && pwd)/install-mac.sh" "$OWNER_KEY"
