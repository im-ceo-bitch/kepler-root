from pathlib import Path
import plistlib,unittest
ROOT=Path(__file__).resolve().parents[2]
class BuildInputTests(unittest.TestCase):
 def test_shared_versions_and_bundle(self):
  ios=plistlib.loads((ROOT/'Config/iOS-Info.plist').read_bytes())
  mac=plistlib.loads((ROOT/'Config/macOS-Info.plist').read_bytes())
  for key in ['CFBundleDisplayName','CFBundleIdentifier','CFBundleShortVersionString']:
   self.assertEqual(ios[key],mac[key])
 def test_macos_test_host_matches_packaged_app(self):
  # The generated target name (SpyderRootMac) is NOT the .app product name.
  # A regression here breaks xcodebuild test with exit code 70 before tests run.
  spec=(ROOT/'project.yml').read_text()
  app_settings=spec.split('  SpyderRootMacTests:',1)[0]
  test_settings=spec.split('  SpyderRootMacTests:',1)[1]
  import re
  app_name=re.search(r'^    PRODUCT_NAME:\s*(\S+)\s*$',app_settings,re.M)
  self.assertIsNotNone(app_name)
  expected=f'$(BUILT_PRODUCTS_DIR)/{app_name.group(1)}.app/Contents/MacOS/{app_name.group(1)}'
  self.assertIn(f"TEST_HOST: '{expected}'",test_settings)
  self.assertIn("BUNDLE_LOADER: '$(TEST_HOST)'",test_settings)
  self.assertIn('      - target: SpyderRootMac',test_settings)
 def test_mac_can_connect_without_public_listener(self):
  ent=plistlib.loads((ROOT/'Config/macOS.entitlements').read_bytes())
  self.assertTrue(ent['com.apple.security.app-sandbox'])
  self.assertTrue(ent['com.apple.security.network.client'])
  self.assertNotIn('com.apple.security.network.server',ent)

 def test_http_error_decoder_is_file_scoped(self):
  source=(ROOT/'App/RootAPI.swift').read_text()
  # Swift disallows nested type declarations in generic functions (request<T>).
  self.assertIn('private struct RootHTTPFault: Decodable',source)
  self.assertLess(source.index('private struct RootHTTPFault: Decodable'),source.index('final class RootAPI'))
  self.assertIn('JSONDecoder().decode(RootHTTPFault.self, from: data)',source)
  self.assertNotIn('struct Fault: Decodable',source)

 def test_rootstore_catch_does_not_shadow_published_error(self):
  # Inside `catch` Swift binds `error` to an immutable Error existential.
  # All writes to the model's @Published String? property must use self.error.
  source=(ROOT/'App/RootStore.swift').read_text()
  import re
  self.assertIn('@Published var error: String?', source)
  self.assertEqual(source.count('self.error = error.localizedDescription'), 5)
  self.assertFalse(re.search(r'(?<![\w.])error\s*=\s*error\.localizedDescription', source))
