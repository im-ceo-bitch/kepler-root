import os,base64,plistlib,re
from pathlib import Path
required=['APPLE_TEAM_ID','APP_STORE_CONNECT_KEY_ID','APP_STORE_CONNECT_ISSUER_ID','APP_STORE_CONNECT_API_KEY_BASE64']
for name in required:
    if not os.environ.get(name):raise SystemExit('Missing GitHub secret: '+name)
if not re.fullmatch('[A-Z0-9]{10}',os.environ['APPLE_TEAM_ID']):raise SystemExit('APPLE_TEAM_ID must be the 10-character team ID')
if not re.fullmatch('[A-Za-z0-9]+',os.environ['APP_STORE_CONNECT_KEY_ID']):raise SystemExit('Invalid key ID')
raw=os.environ['APP_STORE_CONNECT_API_KEY_BASE64'].strip()
try:key=raw.encode() if raw.startswith('-----BEGIN PRIVATE KEY-----') else base64.b64decode(''.join(raw.split()),validate=True)
except Exception:raise SystemExit('API key must be a .p8 file encoded as Base64, or its PEM text')
if b'-----BEGIN PRIVATE KEY-----' not in key:raise SystemExit('Not an App Store Connect .p8 key')
directory=Path(os.environ['RUNNER_TEMP'])/'root-signing';directory.mkdir(mode=0o700,exist_ok=True)
path=directory/('AuthKey_'+os.environ['APP_STORE_CONNECT_KEY_ID']+'.p8');path.write_bytes(key);path.chmod(0o600)
with open(os.environ['GITHUB_ENV'],'a') as f:f.write(f'ASC_KEY_PATH={path}\n')
print('App Store Connect API credentials prepared. No P12 imported.')
