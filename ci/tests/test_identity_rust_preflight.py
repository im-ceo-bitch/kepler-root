"""Regression checks for the Rust E0308 and fail-fast build ordering."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]

class IdentityRustPreflight(unittest.TestCase):
    def test_random_secret_uses_explicit_deref(self):
        source = (ROOT / 'OSLab/identity/src/lib.rs').read_text()
        self.assertNotIn('SigningKey::from_bytes(&random32()?)', source)
        self.assertEqual(source.count('SigningKey::from_bytes(&*random32()?)'), 4)
        self.assertIn('Result<Zeroizing<[u8;32]>>', source)

    def test_rust_failure_stops_before_qt_download(self):
        # Exercise the actual shell script with tool stubs; not a Rust/Qt build.
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            lab = base / 'OSLab'
            lab.mkdir()
            script = lab / 'build-framework.sh'
            script.write_bytes((ROOT / 'OSLab/build-framework.sh').read_bytes())
            tools = base / 'bin'
            tools.mkdir()
            trace = base / 'trace'
            for name, body in {
                'uname': 'echo Darwin',
                'cargo': 'echo "cargo $*" >> "$TRACE"; exit 101',
                'cmake': 'echo cmake >> "$TRACE"; exit 91',
                'rustup': 'echo "rustup $*" >> "$TRACE"',
                'python3': 'echo "python3 $*" >> "$TRACE"; if [[ "$1" == -m ]]; then exit 92; fi',
            }.items():
                f = tools / name
                f.write_text('#!/bin/bash\n' + body + '\n')
                f.chmod(0o755)
            env = dict(os.environ, PATH=str(tools)+os.pathsep+os.environ['PATH'],
                       TRACE=str(trace), RUNNER_TEMP=tmp, SPYDER_LAB_AUTO_QT='1')
            env.pop('QT_IOS_DIR', None)
            result = subprocess.run(['bash', str(script)], env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 101, result.stderr)
            log = trace.read_text()
            self.assertIn('cargo test', log)
            self.assertNotIn('python3 -m venv', log)
            self.assertNotIn('cmake', log)

    def test_arm64_build_precedes_sdk_download(self):
        source = (ROOT / 'OSLab/build-framework.sh').read_text()
        self.assertLess(source.index('cargo test'), source.index('cargo build --release'))
        self.assertLess(source.index('cargo build --release'), source.index('install-qt mac ios'))
        prepare = (ROOT / 'OSLab/prepare-ci.sh').read_text()
        self.assertNotIn('install-qt mac ios', prepare)
        self.assertIn('export SPYDER_LAB_AUTO_QT=1', prepare)
