"""Regression coverage for the iOS-only release spec missing Lab in ca7e4d5."""
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[2]
class IOSLabReleaseSpecTests(unittest.TestCase):
 def test_native_framework_in_ios_only_release(self):
  ios=(ROOT/'project-ios.yml').read_text()
  for token in ('SPYDER_OS_LAB','OSLab/Generated/SpyderLabKit.framework','embed: true','codeSign: true','@executable_path/Frameworks',"TARGETED_DEVICE_FAMILY: '1,2'"):
   self.assertIn(token,ios)
  self.assertNotIn('  SpyderRootMac:',ios)
 def test_unified_ios_settings_are_identical(self):
  self.assertEqual((ROOT/'project-ios.yml').read_text(),(ROOT/'project-lab.yml').read_text().split('  SpyderRootMac:',1)[0])
 def test_release_uses_matching_spec(self):
  archive=(ROOT/'ci/archive.sh').read_text()
  self.assertIn('xcodegen generate --spec project-ios.yml',archive)
  self.assertIn('xcodegen generate --spec project-lab.yml',archive)
  self.assertLess(archive.index('python3 ci/verify.py --prepare-ios'),archive.index('xcodegen generate --spec project-ios.yml'))
 def test_mac_spec_remains_unmodified(self):
  mac=(ROOT/'project.yml').read_text().split('  SpyderRootMac:',1)[1]
  self.assertNotIn('SPYDER_OS_LAB',mac)
  self.assertNotIn('SpyderLabKit.framework',mac)
  self.assertEqual(mac,(ROOT/'project-lab.yml').read_text().split('  SpyderRootMac:',1)[1])
 def test_default_project_requires_native_framework(self):
  default=(ROOT/'project.yml').read_text()
  self.assertEqual(default,(ROOT/'project-lab.yml').read_text())
  self.assertEqual(default.split('  SpyderRootMac:',1)[0],(ROOT/'project-ios.yml').read_text())
  for name in ('project.yml','project-ios.yml','project-lab.yml'):
   ios=(ROOT/name).read_text().split('  SpyderRootMac:',1)[0]
   for token in ('SPYDER_OS_LAB','OSLab/Generated/SpyderLabKit.framework','embed: true','codeSign: true','@executable_path/Frameworks'):
    self.assertIn(token,ios,name)
