from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[2]
class RootLabStartup(unittest.TestCase):
 def test_default_workspace_has_no_admin_key_read(self):
  app=(ROOT/'App/SpyderRootApp.swift').read_text()
  self.assertIn('RootLabWorkspace()',app)
  shell=app.split('private struct RootLabWorkspace: View',1)[1].split('#endif',1)[0]
  self.assertNotIn('SpyderOSLabLauncher.present',shell)
  self.assertNotIn('Text("Spyder OS")',shell)
  self.assertNotIn('root.enter(',shell)
  self.assertIn('RootConsole(requestAdminAccess:',shell)
  self.assertIn('RootWelcome(showWorkspaces: false)',shell)
 def test_preview_first_and_identity_on_demand(self):
  qml=(ROOT/'OSLab/shared/experience/shell/FoundationMain.qml').read_text()
  self.assertIn('property bool lockPreview: labEmbedded',qml)
  self.assertIn('!win.lockPreview && win.identityUIRequested',qml)
  self.assertNotIn('labEmbedded && identityLab.state!=="ready"',qml)
  lock=(ROOT/'OSLab/shared/experience/shell/LockSurface.qml').read_text()
  self.assertIn('root.preview && !root.editing',lock)
  self.assertIn('if(upward>38) root.previewDismissRequested()',lock)
 def test_existing_admin_security_is_preserved(self):
  vault=(ROOT/'App/RootIdentity.swift').read_text()
  self.assertIn('.userPresence',vault)
  store=(ROOT/'App/RootStore.swift').read_text()
  self.assertIn('TreasuryVault.read()',store)
  self.assertIn('guard !busy, connected, let api, let key',store)
 def test_host_switch_and_lifecycle(self):
  bridge=(ROOT/'OSLab/host/IOSBridge.mm').read_text()
  self.assertIn('selector.widthAnchor constraintEqualToConstant:148',bridge)
  self.assertIn('SpyderLabPresentWithoutAnimation',bridge)
  self.assertIn('UIApplicationDidBecomeActiveNotification',bridge)
  self.assertIn('self.view.hidden=YES;[self tearDownRuntime];',bridge)
  self.assertIn('self.view.hidden=NO;[self startRuntime];',bridge)
