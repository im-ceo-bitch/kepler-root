import sys,tempfile,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from devnet_failure_probe import log_summary

class FailureProbeTests(unittest.TestCase):
    def test_only_latest_start_and_no_raw_secrets(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'log';secret='f'*64
            p.write_text('VALIDATOR startup: old\nError: disk full\nVALIDATOR startup: new\nError: missing reactor state with existing votes '+secret+'\n')
            result=log_summary(p)
            self.assertEqual(result['terminal_error_classes'],[['missing_reactor_state']])
            self.assertNotIn(secret,str(result))
    def test_unknown_error_does_not_emit_raw_line(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'log';p.write_text('Error: unknown confidential text\n')
            self.assertEqual(log_summary(p)['terminal_error_classes'],[['unclassified_terminal_error']])
    def test_symlink_not_followed(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'log';p.symlink_to('/etc/passwd')
            self.assertEqual(log_summary(p)['state'],'unreadable')
