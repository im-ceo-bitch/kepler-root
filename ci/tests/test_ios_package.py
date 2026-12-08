"""App Store Connect 90056/90057 and missing symbols regression (run 129752984454)."""
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'ci'))
import verify_ios_package as package


class IOSPackageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.archive = Path(self.tmp.name) / 'Root-ios.xcarchive'
        self.app = self.archive / 'Products/Applications/SpyderRoot.app'
        self.framework = self.app / 'Frameworks/SpyderLabKit.framework'
        self.framework.mkdir(parents=True)
        self.plist = self.framework / 'Info.plist'
        self.original = dict(CFBundleIdentifier=package.IDENTIFIER,
                             CFBundleExecutable=package.NAME, CFBundlePackageType='FMWK',
                             DTPlatformName='iphoneos', MinimumOSVersion='17.0')
        self.plist.write_bytes(plistlib.dumps(self.original))
        (self.framework / package.NAME).write_bytes(b'mock binary')
        (self.app / 'SpyderRoot').write_bytes(b'mock app')
        (self.app / 'Info.plist').write_bytes(plistlib.dumps(dict(
            CFBundleIdentifier='com.spyder.root', CFBundleVersion='224', CFBundleShortVersionString='2.0')))
        self.debug = self.archive / 'dSYMs/SpyderLabKit.framework.dSYM/Contents/Resources/DWARF/SpyderLabKit'
        self.app_debug = self.archive / 'dSYMs/SpyderRoot.app.dSYM/Contents/Resources/DWARF/SpyderRoot'
        for p in (self.debug, self.app_debug):
            p.parent.mkdir(parents=True)
            p.write_bytes(b'mock debug')

    def fake_uuid(self, args, **kwargs):
        p = Path(args[-1])
        number = '838EE069-ECA4-37EE-BCF6-7CF2E2A6F3C2' if p.name == package.NAME else 'A38EE069-ECA4-37EE-BCF6-7CF2E2A6F3C2'
        return f'UUID: {number} (arm64) {p}\n'

    def test_exact_apple_rejection_missing_both_keys(self):
        with self.assertRaisesRegex(ValueError, 'CFBundleShortVersionString'):
            package.verify_framework(self.framework)
        self.plist.write_bytes(plistlib.dumps(dict(self.original, CFBundleShortVersionString=package.VERSION)))
        with self.assertRaisesRegex(ValueError, 'CFBundleVersion'):
            package.verify_framework(self.framework)

    def test_stamp_preserves_sdk_metadata_and_uses_reserved_build(self):
        package.stamp_framework(self.framework, '224')
        info = package.verify_framework(self.framework, '224')
        self.assertEqual(info, dict(self.original, CFBundleVersion='224', CFBundleShortVersionString='1.0.0'))
        package.stamp_framework(self.framework, '225')
        self.assertEqual(package.verify_framework(self.framework, 225)['CFBundleVersion'], '225')

    def test_invalid_version_and_stale_build_rejected(self):
        with self.assertRaisesRegex(ValueError, 'CFBundleVersion'):
            package.stamp_framework(self.framework, '$(CURRENT_PROJECT_VERSION)')
        package.stamp_framework(self.framework, '223')
        with self.assertRaisesRegex(ValueError, 'does not match'):
            package.verify_framework(self.framework, '224')

    def test_complete_archive_verified_without_mutation(self):
        package.stamp_framework(self.framework, '224')
        before = self.plist.read_bytes()
        with mock.patch.object(package.subprocess, 'check_output', side_effect=self.fake_uuid) as run:
            package.verify_archive(self.archive, '224')
        self.assertEqual(run.call_count, 4)
        self.assertEqual(before, self.plist.read_bytes())

    def test_missing_dsym_is_detected_before_upload(self):
        package.stamp_framework(self.framework, '224')
        self.debug.unlink()
        with mock.patch.object(package.subprocess, 'check_output', side_effect=self.fake_uuid):
            with self.assertRaisesRegex(ValueError, 'Missing binary or DWARF'):
                package.verify_archive(self.archive, '224')

    def test_wrong_uuid_is_rejected(self):
        package.stamp_framework(self.framework, '224')
        with mock.patch.object(package.subprocess, 'check_output', side_effect=[
            'UUID: 838EE069-ECA4-37EE-BCF6-7CF2E2A6F3C2 (arm64) binary\n',
            'UUID: A38EE069-ECA4-37EE-BCF6-7CF2E2A6F3C2 (arm64) dwarf\n']):
            with self.assertRaisesRegex(ValueError, 'UUID/architecture mismatch'):
                package.verify_archive(self.archive, '224')

    def test_release_pipeline_checks_real_archive_before_export(self):
        archive = (ROOT / 'ci/archive.sh').read_text()
        upload = (ROOT / 'ci/upload.sh').read_text()
        self.assertLess(archive.index('verify_ios_package.py stamp'), archive.index('xcodegen generate'))
        self.assertLess(archive.index('ditto OSLab/Generated/SpyderLabKit.framework.dSYM'), archive.index('verify_ios_package.py archive'))
        self.assertLess(upload.index('verify_ios_package.py archive'), upload.index('xcodebuild -exportArchive'))
        cmake = (ROOT / 'OSLab/CMakeLists.txt').read_text()
        for key in ('MACOSX_FRAMEWORK_BUNDLE_VERSION', 'MACOSX_FRAMEWORK_SHORT_VERSION_STRING',
                    'XCODE_ATTRIBUTE_CURRENT_PROJECT_VERSION', 'XCODE_ATTRIBUTE_MARKETING_VERSION',
                    'XCODE_ATTRIBUTE_DEBUG_INFORMATION_FORMAT "dwarf-with-dsym"'):
            self.assertIn(key, cmake)

    def test_real_cli_rejects_broken_plist_and_accepts_fixed_one(self):
        cmd = [sys.executable, str(ROOT/'ci/verify_ios_package.py')]
        failure = subprocess.run(cmd + ['framework', str(self.framework)], capture_output=True, text=True)
        self.assertNotEqual(failure.returncode, 0)
        self.assertIn('CFBundleShortVersionString', failure.stderr)
        subprocess.run(cmd + ['stamp', str(self.framework), '--build', '224'], check=True, capture_output=True)
        subprocess.run(cmd + ['framework', str(self.framework), '--build', '224'], check=True, capture_output=True)
