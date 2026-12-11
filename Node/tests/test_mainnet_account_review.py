import copy
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import mainnet_account_review as review

ADDRESS = 'spider1wkvhwmpssh3lnksdzvr3av954dg062lkx52pfs'
PIN = {'chain_id': 'spider-mainnet-v1-'+'a'*64, 'genesis_hash': 'b'*64,
       'height': 0, 'tip': 'b'*64, 'state_root': 'c'*64}
VIEW = {'schema': 1, 'status': 'OFFLINE_SECURED_REHEARSAL_ONLY', 'asset': 'SPD', 'decimals': 9,
        'checkpoint': PIN, 'address': ADDRESS, 'timestamp_ms': '100', 'balance_atomic': '100',
        'vesting_locked_atomic': '40', 'bonded_atomic': '30', 'model_available_atomic': '30',
        'nonce': '0', 'issued_atomic': str(review.GENESIS), 'unpaid_reward_pool_atomic': '0',
        'max_supply_atomic': str(review.MAX_SUPPLY), **dict.fromkeys(review.FLAGS, False)}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


class AccountReviewTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name) / 'home'
        self.home.mkdir(mode=0o700)
        self.binary = Path(self.tmp.name) / 'fake-verifier'
        self.paths = {name: Path(self.tmp.name)/name for name in review.INPUT_NAMES}
        for p in self.paths.values():
            p.write_text('{}')
        self.paths['checkpoint'].write_text(json.dumps(PIN))
        self.write_verifier(VIEW)

    def write_verifier(self, view, exit_code=0):
        # Real subprocess invocation of a test fixture, NOT native verification.
        self.binary.write_text('#!'+sys.executable+'\nimport sys\nprint("OFFLINE_CANDIDATE_VERIFIED fixture")\nprint('+repr(json.dumps(view))+')\nsys.exit('+str(exit_code)+')\n')
        self.binary.chmod(0o700)
        self.pins = {name: digest(p) for name,p in self.paths.items()}
        self.pins['verifier'] = digest(self.binary)

    def publish(self):
        return review.publish(self.home, self.binary, self.pins, self.paths, ADDRESS, 100, "legacy")

    def test_publish_and_load(self):
        self.assertIsNone(review.load_review(self.home))
        report = self.publish()
        self.assertEqual(review.load_review(self.home), report)
        self.assertEqual((self.home/review.REPORT).stat().st_mode & 0o777, 0o600)
        self.assertEqual(report['view']['model_available_atomic'], '30')

    def test_signed_funded_mode_cannot_fall_back_to_legacy(self):
        with self.assertRaises(ValueError):
            review.publish(self.home, self.binary, self.pins, self.paths, ADDRESS, 100)
        self.write_verifier(dict(VIEW, status='OFFLINE_SIGNED_FUNDED_REHEARSAL_ONLY'))
        report = review.publish(self.home, self.binary, self.pins, self.paths, ADDRESS, 100)
        self.assertEqual(report['mode'], 'SIGNED_FUNDED_REHEARSAL_ONLY')
        report['mode'] = 'LEGACY_SECURED_REHEARSAL_ONLY'
        with self.assertRaises(ValueError): review.validate_report(report)

    def test_wrong_binary_pin(self):
        self.pins['verifier'] = '0'*64
        with self.assertRaises(ValueError): self.publish()
        self.assertIsNone(review.load_review(self.home))

    def test_input_substitution_preserves_previous_report(self):
        report = self.publish()
        self.paths['history'].write_text('[{}]')
        with self.assertRaises(ValueError): self.publish()
        self.assertEqual(review.load_review(self.home), report)

    def test_checkpoint_mismatch(self):
        view = copy.deepcopy(VIEW); view['checkpoint']['state_root'] = 'd'*64
        self.write_verifier(view)
        with self.assertRaises(ValueError): self.publish()

    def test_address_mismatch(self):
        view = dict(VIEW, address='spider1wfzkwgzpyqm6dveelzzvumv3hdxvzca8kf0c4w')
        self.write_verifier(view)
        with self.assertRaises(ValueError): self.publish()

    def test_all_live_flags_rejected(self):
        for key in review.FLAGS:
            for invalid in (True, 0, None):
                with self.subTest(key=key, invalid=invalid), self.assertRaises(ValueError):
                    review.validate_view(dict(VIEW, **{key: invalid}))

    def test_bad_amounts_and_supply(self):
        for patch in ({'balance_atomic': '000100'}, {'bonded_atomic': '31'},
                      {'issued_atomic': str(review.MAX_SUPPLY+1)}, {'unpaid_reward_pool_atomic': '1'},
                      {'nonce': '18446744073709551616'}, {'balance_atomic': 100},
                      {'model_available_atomic': '-1'}, {'max_supply_atomic': '0'}):
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                review.validate_view(dict(VIEW, **patch))

    def test_timestamp_bound_and_verifier_failure(self):
        self.write_verifier(dict(VIEW, timestamp_ms='101'))
        with self.assertRaises(ValueError): self.publish()
        self.write_verifier(VIEW, 1)
        with self.assertRaises(subprocess.CalledProcessError): self.publish()

    def test_report_permissions_symlink_and_duplicate_fields(self):
        self.publish(); p=self.home/review.REPORT
        p.chmod(0o644); self.assertIsNone(review.load_review(self.home))
        p.chmod(0o600); original=p.read_bytes()
        p.write_bytes(b'{"schema":1,"schema":1}'); self.assertIsNone(review.load_review(self.home))
        p.write_bytes(original); target=p.with_name('other'); p.rename(target); p.symlink_to(target)
        self.assertIsNone(review.load_review(self.home))

    def test_report_live_tampering(self):
        report=self.publish(); report['view']['transfer_enabled']=True
        (self.home/review.REPORT).write_text(json.dumps(report))
        self.assertIsNone(review.load_review(self.home))

    def test_non_regular_input(self):
        self.paths['history'].unlink(); os.mkfifo(self.paths['history'])
        with self.assertRaises(ValueError): self.publish()


if __name__ == '__main__': unittest.main()
