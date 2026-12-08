"""Regression of the actual run 129752984454 QML failure."""
import sys
import unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'ci'))
from verify_qml_scan import verify

class QmlRuntimeTests(unittest.TestCase):
    def test_rejects_real_qt_scanner_error_even_if_configure_succeeds(self):
        log="/runner/OSLab/build-ios/qt/generated/experience/shell/FoundationMain.qml:112:Unexpected token `;'\n-- Configuring done\n-- Generating done\n"
        with self.assertRaisesRegex(SystemExit, 'FoundationMain.qml:112'):
            verify(log)

    def test_clean_configure_does_not_fail(self):
        verify('-- Configuring done\n-- Generating done\n-- Build files have been written to: /tmp/build\n')

    def test_sleep_handler_preserved_without_invalid_separator(self):
        qml=(ROOT/'OSLab/shared/experience/shell/FoundationMain.qml').read_text()
        self.assertIn('onSleepRequested: { win.showLockPreview(); win.screenAsleep=true }\n',qml)
        self.assertNotRegex(qml,r'onSleepRequested:\s*\{[^}]*\}\s*;')

    def test_parser_gate_precedes_native_build(self):
        script=(ROOT/'OSLab/build-framework.sh').read_text()
        self.assertIn('set -euo pipefail',script)
        self.assertLess(script.index('tee "$out/qml-configure.log"'),script.index('python3 ci/verify_qml_scan.py'))
        self.assertLess(script.index('python3 ci/verify_qml_scan.py'),script.index('cmake --build'))

    def test_failure_reports_stage_and_qml_errors(self):
        bridge=(ROOT/'OSLab/host/IOSBridge.mm').read_text()
        runtime=(ROOT/'OSLab/host/Runtime.h').read_text()
        for stage in ('LAB-01','LAB-05'):
            self.assertIn(stage,bridge)
        for stage in ('LAB-02','LAB-03','LAB-04'):
            self.assertIn(stage,runtime)
        self.assertIn('QQmlApplicationEngine::warnings',runtime)
        self.assertIn('QObject::disconnect(connection)',runtime)
        self.assertIn('startupError.toUtf8()',bridge)
        self.assertIn('QFile::exists',runtime)
        self.assertNotIn('Qt runtime could not start. Exit and review the Lab build.',bridge)
