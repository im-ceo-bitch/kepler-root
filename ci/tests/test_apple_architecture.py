"""Regression for run 129742823409 and later architecture checks.

The fake xcrun deliberately rejects the exact command that Apple lipo rejected.
This exercises the full shell control flow without claiming to build Apple code.
"""
from pathlib import Path
import os
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class AppleArchitectureTests(unittest.TestCase):
    def test_all_release_lipo_calls_use_input_before_verify_arch(self):
        calls = []
        for path in [ROOT / 'OSLab/prepare-ci.sh', ROOT / 'OSLab/build-framework.sh', ROOT / 'ci/archive.sh']:
            for line in path.read_text().splitlines():
                if re.search(r'\blipo\b.*-verify_arch', line):
                    calls.append(line)
                    self.assertRegex(line, r'^\s*xcrun lipo "[^"\n]+" -verify_arch (arm64|x86_64 arm64)$')
        self.assertEqual(len(calls), 6)

    def test_framework_pipeline_reaches_qt_and_checks_both_binaries(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            lab = base / 'OSLab'
            lab.mkdir()
            (lab / 'build-framework.sh').write_bytes((ROOT/'OSLab/build-framework.sh').read_bytes())
            tools = base / 'bin'
            tools.mkdir()
            qt = base / 'qt-sdk'
            (qt/'bin').mkdir(parents=True)
            trace = base/'trace'
            def stub(path, body):
                path.write_text('#!/bin/bash\nset -euo pipefail\n'+body+'\n')
                path.chmod(0o755)
            stub(lab/'smoke-qml.sh', 'echo qml-runtime-smoke >> "$TRACE"')
            stub(tools/'uname', 'echo Darwin')
            stub(tools/'rustup', 'echo "rustup $*" >> "$TRACE"')
            stub(tools/'python3', 'echo "python3 $*" >> "$TRACE"')
            stub(tools/'cargo', '''echo "cargo $*" >> "$TRACE"
if [[ "$1" == build ]]; then
  mkdir -p OSLab/build-ios/rust-ios/aarch64-apple-ios/release
  echo mock > OSLab/build-ios/rust-ios/aarch64-apple-ios/release/libspyder_os_identity.a
fi''')
            stub(tools/'xcrun', '''if [[ "$1" == --sdk ]]; then echo /mock/iphoneos.sdk; exit 0; fi
[[ $# == 4 && "$1" == lipo && -s "$2" && "$3" == -verify_arch && "$4" == arm64 ]]
echo "lipo $2 $3 $4" >> "$TRACE"''')
            stub(qt/'bin/qt-cmake', 'echo "qt-cmake $*" >> "$TRACE"')
            stub(tools/'cmake', '''echo "cmake $*" >> "$TRACE"
mkdir -p OSLab/build-ios/qt/Release-iphoneos/SpyderLabKit.framework
echo mock > OSLab/build-ios/qt/Release-iphoneos/SpyderLabKit.framework/SpyderLabKit
mkdir -p OSLab/build-ios/qt/Release-iphoneos/SpyderLabKit.framework.dSYM/Contents/Resources/DWARF
echo mock > OSLab/build-ios/qt/Release-iphoneos/SpyderLabKit.framework.dSYM/Contents/Resources/DWARF/SpyderLabKit''')
            stub(tools/'nm', 'echo "000001 T _SpyderLabPresent"; echo "000002 T _SpyderLabPresentWithoutAnimation"')
            stub(tools/'otool', 'printf "mock:\\n /usr/lib/libc++.1.dylib (compatibility version 1.0.0)\\n"')
            stub(tools/'ditto', 'cp -R "$1" "$2"')
            env = dict(os.environ, PATH=str(tools)+os.pathsep+os.environ['PATH'], TRACE=str(trace), QT_IOS_DIR=str(qt), RUNNER_TEMP=tmp)
            env.pop('QT_HOST_PATH', None)
            result = subprocess.run(['bash', str(lab/'build-framework.sh')], env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout+'\n'+result.stderr)
            self.assertTrue((lab/'Generated/SpyderLabKit.framework/SpyderLabKit').is_file())
            self.assertTrue((lab/'Generated/SpyderLabKit.framework.dSYM/Contents/Resources/DWARF/SpyderLabKit').is_file())
            log = trace.read_text()
            self.assertEqual(log.count('lipo '), 2)
            self.assertLess(log.index('libspyder_os_identity.a -verify_arch'), log.index('qt-cmake '))
            self.assertIn('cargo build --release --locked', log)
            self.assertLess(log.index('qml-runtime-smoke'), log.index('cmake --build'))

    def test_native_objcxx_and_platform_plugin_configured(self):
        cmake = (ROOT/'OSLab/CMakeLists.txt').read_text()
        self.assertIn('set(CMAKE_OBJCXX_STANDARD 17)', cmake)
        self.assertIn('qt_import_plugins(${t} INCLUDE Qt6::QIOSIntegrationPlugin)', cmake)
        self.assertIn('1.100.1', (ROOT/'OSLab/prepare-ci.sh').read_text())
