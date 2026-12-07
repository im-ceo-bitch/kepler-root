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
assert 'SPYDER_OS_LAB' in (root.parent/'project.yml').read_text()
assert (root.parent/'project.yml').read_bytes()==(root.parent/'project-lab.yml').read_bytes()
ios=(root.parent/'project.yml').read_text().split('  SpyderRootMac:',1)[0]
mac=(root.parent/'project.yml').read_text().split('  SpyderRootMac:',1)[1]
assert 'framework: OSLab/Generated/SpyderLabKit.framework' in ios
assert 'SPYDER_OS_LAB' not in mac and 'SpyderLabKit.framework' not in mac
assert 'SPYDER_OS_LAB' in (root.parent/'project-lab.yml').read_text()
print(f'{len(actual)} upstream files verified; 5 shared adaptations + 3 additions; iOS Lab enabled; macOS target unchanged.')

for rel in ['identity/Cargo.toml','identity/src/lib.rs','host/IdentityEngine.cpp','host/IdentityStorage.mm']:
 assert (root/rel).is_file(),rel
assert 'identityLab' in (shared/'shell/FoundationMain.qml').read_text()
assert 'SPYDER_IDENTITY_LIBRARY' in (root/'CMakeLists.txt').read_text()
print('Identity integration source checks passed (not a compiled iOS test).')
