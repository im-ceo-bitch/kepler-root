from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, mock
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import verify_lab_binary


class LabBinaryTests(TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.binary = Path(self.temp.name) / 'SpyderLabKit'
        self.binary.touch()
        self.name = '@rpath/SpyderLabKit.framework/SpyderLabKit'
        self.install = f'{self.binary}:\n{self.name}\n'
        self.links = f'{self.binary}:\n {self.name} (compatibility version 1.0.0)\n /usr/lib/libc++.1.dylib (compatibility version 1.0.0)\n'
        self.symbols = '000000000001 T _SpyderLabPresent\n'

    def check(self, install, links, symbols, undefined=""):
        with mock.patch.object(verify_lab_binary.subprocess, 'check_output', side_effect=[install, links, symbols, undefined]):
            verify_lab_binary.verify(self.binary)

    def test_self_contained_framework(self):
        self.check(self.install, self.links, self.symbols)

    def test_wrong_install_name(self):
        with self.assertRaisesRegex(SystemExit, 'install name'):
            self.check('binary:\n/tmp/SpyderLabKit\n', self.links, self.symbols)

    def test_unbundled_qt_dependency(self):
        with self.assertRaisesRegex(SystemExit, 'not self-contained'):
            self.check(self.install, self.links + ' @rpath/QtCore.framework/QtCore (compatibility version 1.0.0)\n', self.symbols)

    def test_missing_entry_point(self):
        with self.assertRaisesRegex(SystemExit, 'not exported'):
            self.check(self.install, self.links, '000000000001 T _other\n')

    def test_exported_main_rejected(self):
        with self.assertRaisesRegex(SystemExit, 'must not export'):
            self.check(self.install, self.links, self.symbols + '000000000002 T _main\n')

    def test_unresolved_main_rejected(self):
        with self.assertRaisesRegex(SystemExit, 'unresolved'):
            self.check(self.install, self.links, self.symbols, '                 U _main\n')
