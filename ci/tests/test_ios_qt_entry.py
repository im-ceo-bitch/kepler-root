"""Regression for Qt 6.10.2's iOS _main reference (run 129747540677)."""
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'OSLab/host/IOSQtEntry.cpp'


class QtEntryTests(unittest.TestCase):
    def test_bridge_is_in_ios_target_only_and_arc_enabled(self):
        cmake = (ROOT / 'OSLab/CMakeLists.txt').read_text()
        self.assertIn('qt_add_library(SpyderLabKit SHARED MANUAL_FINALIZATION host/IOSQtEntry.cpp', cmake)
        self.assertIn('XCODE_ATTRIBUTE_CLANG_ENABLE_OBJC_ARC YES', cmake)
        self.assertIn('XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER com.spyder.root.labkit', cmake)
        for name in ('IOSBridge.mm', 'IdentityStorage.mm'):
            self.assertIn('#if !__has_feature(objc_arc)', (ROOT/'OSLab/host'/name).read_text())
        bridge = (ROOT / 'OSLab/host/IOSBridge.mm').read_text()
        self.assertNotIn('qt_main_wrapper(', bridge)
        self.assertNotIn('UIApplicationMain(', bridge)

    @unittest.skipUnless(sys.platform == 'darwin' or (shutil.which('clang++') and shutil.which('llvm-objdump')), 'Mach-O toolchain unavailable')
    def test_real_arm64_macho_symbol(self):
        with tempfile.TemporaryDirectory() as tmp:
            obj = Path(tmp) / 'entry.o'
            compiler = ['xcrun', '--sdk', 'iphoneos', 'clang++'] if sys.platform == 'darwin' else ['clang++']
            subprocess.run(compiler + ['-target', 'arm64-apple-ios17.0', '-c', str(SOURCE), '-o', str(obj)], check=True, capture_output=True)
            if sys.platform == 'darwin':
                symbols = subprocess.check_output(['nm', '-m', str(obj)], text=True)
                self.assertRegex(symbols, r'private external _main\b')
            else:
                symbols = subprocess.check_output(['llvm-objdump', '--macho', '--syms', str(obj)], text=True)
                self.assertRegex(symbols, r'\.hidden _main\b')

    @unittest.skipUnless(sys.platform == 'darwin', 'requires Apple SDK and linker')
    def test_real_ios_dylib_link_and_hidden_main(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ref = root / 'reference.cpp'
            ref.write_text('extern "C" int main(int, char **);\nextern "C" int SpyderLabPresent(int n, char **p) { return main(n,p); }\n')
            out = root / 'SpyderLabKit'
            # The reference has the same external _main symbol as Qt's trampoline.
            sdk = subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip()
            cmd = ['xcrun', '--sdk', 'iphoneos', 'clang++', '-target', 'arm64-apple-ios17.0', '-isysroot', sdk, '-dynamiclib', '-Wl,-install_name,@rpath/SpyderLabKit.framework/SpyderLabKit', str(ref), '-o', str(out)]
            failure = subprocess.run(cmd, capture_output=True, text=True)
            self.assertNotEqual(failure.returncode, 0)
            self.assertIn('_main', failure.stderr)
            subprocess.run(cmd + [str(SOURCE)], check=True, capture_output=True)
            sys.path.insert(0, str(ROOT/'ci'))
            import verify_lab_binary
            verify_lab_binary.verify(out)
