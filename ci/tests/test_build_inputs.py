from pathlib import Path
import plistlib,unittest
ROOT=Path(__file__).resolve().parents[2]
class BuildInputTests(unittest.TestCase):
 def test_shared_versions_and_bundle(self):
  ios=plistlib.loads((ROOT/'Config/iOS-Info.plist').read_bytes())
  mac=plistlib.loads((ROOT/'Config/macOS-Info.plist').read_bytes())
  for key in ['CFBundleDisplayName','CFBundleIdentifier','CFBundleShortVersionString']:
   self.assertEqual(ios[key],mac[key])
 def test_mac_can_connect_without_public_listener(self):
  ent=plistlib.loads((ROOT/'Config/macOS.entitlements').read_bytes())
  self.assertTrue(ent['com.apple.security.app-sandbox'])
  self.assertTrue(ent['com.apple.security.network.client'])
  self.assertNotIn('com.apple.security.network.server',ent)
