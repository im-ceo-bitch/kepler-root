from pathlib import Path
import hashlib,json
root=Path(__file__).resolve().parent
up=root/'upstream/experience'; shared=root/'shared/experience'
expected=json.loads((root/'upstream-sha256.json').read_text())
actual={str(f.relative_to(up)):hashlib.sha256(f.read_bytes()).hexdigest() for f in up.rglob('*') if f.is_file()}
assert actual==expected
changed={k for k,v in expected.items() if hashlib.sha256((shared/k).read_bytes()).hexdigest()!=v}
assert changed=={'shell/HomeScreen.qml','shell/LockSurface.qml','shell/FoundationMain.qml','shell/FoundationPanel.qml','shell/FoundationSettings.qml'},changed
assert {str(f.relative_to(shared)) for f in shared.rglob('*') if f.is_file()}-set(expected)=={'components/DynamicDock.qml','components/SpyderWallpaper.qml','shell/IdentityOnboarding.qml'}
assert 'dockHeight: 112' in (shared/'components/DynamicDock.qml').read_text()
assert 'onDoubleClicked:win.screenAsleep=false' in (shared/'shell/FoundationMain.qml').read_text()
# All iOS project entry points must ship the same native Lab. Mac targets are independent.
full = (root.parent/'project.yml').read_text()
assert full == (root.parent/'project-lab.yml').read_text(), 'Default and unified specs drifted'
ios = full.split('  SpyderRootMac:', 1)[0]
assert ios == (root.parent/'project-ios.yml').read_text(), 'iOS-only spec drifted'
for token in ('SPYDER_OS_LAB', 'OSLab/Generated/SpyderLabKit.framework', 'embed: true', 'codeSign: true'):
 assert token in ios, f'Missing iOS Lab contract: {token}'
assert 'SPYDER_OS_LAB' not in full.split('  SpyderRootMac:', 1)[1]
assert 'SpyderLabKit.framework' not in full.split('  SpyderRootMac:', 1)[1]
print(f'{len(actual)} upstream files verified; 5 shared adaptations + 3 additions; all iOS Xcode specs include native Lab; Mac targets independent.')

for rel in ['identity/Cargo.toml','identity/src/lib.rs','host/IdentityEngine.cpp','host/IdentityStorage.mm']:
 assert (root/rel).is_file(),rel
assert 'identityLab' in (shared/'shell/FoundationMain.qml').read_text()
assert 'SPYDER_IDENTITY_LIBRARY' in (root/'CMakeLists.txt').read_text()
print('Identity integration source checks passed (not a compiled iOS test).')
