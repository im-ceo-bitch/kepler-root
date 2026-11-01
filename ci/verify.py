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
