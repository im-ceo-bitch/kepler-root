from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[2]
class LabIntegrationTests(unittest.TestCase):
 def test_workspace_routes_and_exit(self):
  app=(ROOT/'App/SpyderRootApp.swift').read_text()
  for token in ['RootPanel("Рабочие среды")','Label("Spyder Root"','Label("Spider Connect"','fullScreenCover(isPresented: $showMobileConnect)']:
   self.assertIn(token,app)
  self.assertNotIn('SpyderOSLabLauncher.present(',app)
  self.assertNotIn('Label("Spyder OS Lab"',app)
  bridge=(ROOT/'OSLab/host/IOSBridge.mm').read_text()
  self.assertIn('initWithItems:@[@"Spyder OS",@"Root"]',bridge)
  self.assertIn('workspaceChanged:',bridge)
  self.assertIn('UIApplicationDidEnterBackgroundNotification',bridge)
 def test_release_build_does_not_fallback(self):
  verify=(ROOT/'ci/verify.py').read_text(); archive=(ROOT/'ci/archive.sh').read_text()
  self.assertIn('OSLab/prepare-ci.sh',verify)
  self.assertIn('xcodegen generate --spec project-lab.yml',archive)
  self.assertIn('refusing standard iOS archive',archive)
  self.assertIn('OS Lab missing from iOS archive',archive)
  self.assertIn('otool -L',archive)
  spec=(ROOT/'project-lab.yml').read_text(); regular=(ROOT/'project.yml').read_text()
  self.assertIn('SPYDER_OS_LAB',spec)
  self.assertEqual(spec.split('  SpyderRootMac:',1)[1],regular.split('  SpyderRootMac:',1)[1])
 def test_no_privileged_connect_emulation(self):
  mobile=(ROOT/'App/OSLab/SpiderConnectMobileWorkspace.swift').read_text()
  self.assertIn('На iPhone нет доступа к Heimdall',mobile)
  self.assertNotIn('RootStore',mobile)
  self.assertNotIn('Process()',mobile)
