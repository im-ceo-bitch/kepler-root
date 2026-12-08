"""Regression for the actual fd07d50 release inputs, without an Apple SDK."""
from pathlib import Path
from unittest import TestCase, mock
import os
import runpy
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]


class LabReleasePreflightTests(TestCase):
    def calls(self, platform, env, args=()):
        path = str(ROOT / 'ci/verify.py')
        with mock.patch.object(sys, 'platform', platform), \
             mock.patch.object(sys, 'argv', [path, *args]), \
             mock.patch.object(sys, 'path', [str(ROOT/'ci'), *sys.path]), \
             mock.patch.dict(os.environ, env, clear=True), \
             mock.patch.object(subprocess, 'run') as run:
            runpy.run_path(path, run_name='__main__')
        return [call.args[0] for call in run.call_args_list]

    def test_release_prepares_before_unified_xcodegen(self):
        for platform in ('ios', 'both'):
            calls = self.calls('darwin', {'GITHUB_ACTIONS': 'true', 'PLATFORM': platform})
            self.assertEqual(calls, [['python3', 'OSLab/verify.py'], ['bash', 'OSLab/prepare-ci.sh']])

    def test_linux_and_source_only_do_not_install_qt(self):
        for system, env in [('linux', {'GITHUB_ACTIONS': 'true', 'PLATFORM': 'both'}),
                            ('darwin', {}), ('darwin', {'GITHUB_ACTIONS': 'true', 'PLATFORM': 'macos'})]:
            self.assertEqual(self.calls(system, env), [['python3', 'OSLab/verify.py']])

    def test_archive_explicitly_prepares(self):
        self.assertEqual(self.calls('darwin', {}, ('--prepare-ios',))[-1], ['bash', 'OSLab/prepare-ci.sh'])

    def test_canonical_framework_build_and_swift_version(self):
        self.assertIn('bash OSLab/build-framework.sh', (ROOT/'OSLab/build-ios.sh').read_text())
        self.assertIn('rustup target add aarch64-apple-ios', (ROOT/'OSLab/build-framework.sh').read_text())
        for file in ('project.yml', 'project-ios.yml', 'project-lab.yml'):
            self.assertIn("SWIFT_VERSION: '5.0'", (ROOT/file).read_text())
