"""Regression for 129460822943: keep native lab wired into release inputs."""
from pathlib import Path
import unittest, subprocess, sys
ROOT=Path(__file__).resolve().parents[2]
class IdentityLabCIContract(unittest.TestCase):
    def test_workspace_route_and_exit(self):
        app=(ROOT/'App/SpyderRootApp.swift').read_text()
        self.assertIn('RootPanel("Рабочие среды")',app)
        self.assertNotIn('SpyderOSLabLauncher.present(',app)
        self.assertNotIn('Label("Spyder OS Lab"',app)
        self.assertIn('#if os(iOS) && SPYDER_OS_LAB',app)
        bridge=(ROOT/'OSLab/host/IOSBridge.mm').read_text()
        self.assertIn('initWithItems:@[@"Spyder OS",@"Root"]',bridge)
        self.assertIn('workspaceChanged:',bridge)
        self.assertIn('dismissViewControllerAnimated:',bridge)
    def test_release_requires_native_framework(self):
        verify=(ROOT/'ci/verify.py').read_text()
        self.assertIn("subprocess.run(['bash', 'OSLab/prepare-ci.sh'], cwd=root, check=True)",verify)
        spec=(ROOT/'project.yml').read_text()
        ios,mac=spec.split('  SpyderRootMac:',1)
        self.assertIn('SPYDER_OS_LAB',ios)
        self.assertIn('framework: OSLab/Generated/SpyderLabKit.framework',ios)
        self.assertIn('embed: true',ios)
        self.assertIn('codeSign: true',ios)
        self.assertNotIn('SPYDER_OS_LAB',mac)
        self.assertNotIn('SpyderLabKit.framework',mac)
        self.assertEqual(spec,(ROOT/'project-lab.yml').read_text())
        self.assertIn('cargo test', (ROOT/'OSLab/build-framework.sh').read_text())
        self.assertIn('xcrun lipo "$lab" -verify_arch arm64', (ROOT/'ci/archive.sh').read_text())
        self.assertIn('OS Lab framework missing', (ROOT/'ci/archive.sh').read_text())
    def test_source_verification(self):
        subprocess.run([sys.executable,str(ROOT/'OSLab/verify.py')],cwd=ROOT,check=True,capture_output=True)
    def test_shell_syntax(self):
        for name in ('OSLab/prepare-ci.sh','OSLab/build-framework.sh','OSLab/build-ios.sh','ci/archive.sh'):
            subprocess.run(['bash','-n',str(ROOT/name)],check=True,capture_output=True)
