from pathlib import Path
import json,plistlib
root=Path(__file__).resolve().parents[1]
for name in ['App/SpyderRootApp.swift','App/RootIdentity.swift','App/RootAPI.swift','App/RootStore.swift','project.yml','Node/service.py']:
 assert (root/name).is_file(),name
for p in (root/'Config').glob('*'):plistlib.loads(p.read_bytes())
for p in (root/'App/Assets.xcassets').rglob('Contents.json'):
 data=json.loads(p.read_text())
 for item in data.get('images',[]):assert (p.parent/item['filename']).is_file()
assert 'com.spyder.root' in (root/'project.yml').read_text()
print('Root source, plist files and image assets verified.')

# Music is retired. Do not build the stale module even if its files remain.
entry = (root / 'App/SpyderRootApp.swift').read_text()
assert 'RootMusicWorkspace' not in entry
assert 'RootScene()' in entry
project_spec = (root / 'project.yml').read_text()
assert project_spec.count("- 'Music/**'") == 2
assert project_spec.count("- 'RootMusicWorkspace.swift'") == 2
print('Root entry and archived Music exclusions verified.')

# Validate both the source entitlement and target association. A true value in
# the plist alone is not evidence that an exported binary was signed with it.
mac_entitlements=plistlib.loads((root/'Config/macOS.entitlements').read_bytes())
for key in ('com.apple.security.app-sandbox', 'com.apple.security.network.client'):
 assert mac_entitlements.get(key) is True, f'Missing macOS signing entitlement: {key}'
project=(root/'project.yml').read_text()
mac_section=project.split('  SpyderRootMac:',1)[1].split('  SpyderRootMacTests:',1)[0]
assert 'CODE_SIGN_ENTITLEMENTS: Config/macOS.entitlements' in mac_section
assert (root/'ci/verify_macos_signature.py').is_file()
print('macOS sandbox source and target configuration verified.')

# Refuse drift between the pinned, reviewed Blockchain source and Root Engine.
from verify_engine_snapshot import check as verify_engine_snapshot
verify_engine_snapshot()

# Source checks also run on Linux. On macOS release CI, prepare before XcodeGen
# because the unified workflow runs its macOS XCTest phase before archive.sh.
import argparse, subprocess, os, sys
parser = argparse.ArgumentParser()
parser.add_argument('--prepare-ios', action='store_true')
args = parser.parse_args()
subprocess.run(['python3', 'OSLab/verify.py'], cwd=root, check=True)
# Keep all three shipping iOS project entry points identical.
lab_spec = (root/'project-lab.yml').read_text()
ios_spec = (root/'project-ios.yml').read_text()
assert (root/'project.yml').read_text() == lab_spec, 'Default Xcode spec drifted from unified Lab spec'
assert ios_spec == lab_spec.split('  SpyderRootMac:', 1)[0], 'iOS-only spec drifted from the unified Lab spec'
assert 'SPYDER_OS_LAB' in ios_spec and 'OSLab/Generated/SpyderLabKit.framework' in ios_spec
assert 'embed: true' in ios_spec and 'codeSign: true' in ios_spec
print('Default, iOS-only and unified Lab release specifications verified.')
release_ci = (sys.platform == 'darwin' and os.environ.get('GITHUB_ACTIONS') == 'true'
              and os.environ.get('PLATFORM') in ('ios', 'both'))
if args.prepare_ios or release_ci:
 subprocess.run(['bash', 'OSLab/prepare-ci.sh'], cwd=root, check=True)
