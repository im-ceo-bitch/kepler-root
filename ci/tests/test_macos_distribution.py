"""Regressions for the macOS signing failure (ITMS-90296) and iOS gating."""
import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from importlib.util import module_from_spec, spec_from_file_location

ROOT = Path(__file__).resolve().parents[2]
spec = spec_from_file_location('verify_macos_signature', ROOT / 'ci/verify_macos_signature.py')
module = module_from_spec(spec)
spec.loader.exec_module(module)


class MacSigningTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.app = Path(self.folder.name) / 'SpyderRoot.app'
        executable = self.app / 'Contents/MacOS/SpyderRoot'
        executable.parent.mkdir(parents=True)
        executable.write_bytes(b'example')

    def tearDown(self):
        self.folder.cleanup()

    def _fake_codesign(self, entitlements):
        def run(cmd, **kwargs):
            if '--display' in cmd:
                return subprocess.CompletedProcess(cmd, 0, plistlib.dumps(entitlements), b'')
            return subprocess.CompletedProcess(cmd, 0, b'', b'')
        return run

    def test_valid_signed_entitlements_pass(self):
        with mock.patch.object(module.subprocess, 'run', side_effect=self._fake_codesign({
            'com.apple.security.app-sandbox': True,
            'com.apple.security.network.client': True,
        })) as run:
            module.verify(self.app)
            self.assertEqual(run.call_count, 2)

    def test_missing_sandbox_in_signature_is_fatal(self):
        with mock.patch.object(module.subprocess, 'run', side_effect=self._fake_codesign({
            'com.apple.security.network.client': True,
        })):
            with self.assertRaisesRegex(RuntimeError, 'app-sandbox'):
                module.verify(self.app)

    def test_unsigned_binary_is_fatal(self):
        with mock.patch.object(module.subprocess, 'run', return_value=subprocess.CompletedProcess(
            ['codesign'], 1, b'', b'not signed')):
            with self.assertRaisesRegex(RuntimeError, 'no readable code-signing'):
                module.verify(self.app)

    def test_malformed_signed_entitlements_are_fatal(self):
        with mock.patch.object(module.subprocess, 'run', return_value=subprocess.CompletedProcess(
            ['codesign'], 0, b'no valid plist', b'')):
            with self.assertRaisesRegex(RuntimeError, 'Unable to parse'):
                module.verify(self.app)

    def test_config_and_signature_checker_connected(self):
        ent = plistlib.loads((ROOT / 'Config/macOS.entitlements').read_bytes())
        self.assertTrue(ent['com.apple.security.app-sandbox'])
        self.assertTrue(ent['com.apple.security.network.client'])
        archive = (ROOT / 'ci/archive.sh').read_text()
        self.assertIn('codesign --force --sign - --options runtime', archive)
        self.assertIn('--entitlements Config/macOS.entitlements', archive)
        self.assertIn('python3 ci/verify_macos_signature.py "$app"', archive)
        self.assertIn('python3 ci/verify_macos_signature.py', (ROOT / 'ci/upload.sh').read_text())



if __name__ == '__main__':
    unittest.main()
