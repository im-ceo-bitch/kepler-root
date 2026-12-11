"""Review-gate regression: Root's included Blockchain must match the pinned snapshot."""
import importlib.util
import json
import shutil
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / 'ci/verify_engine_snapshot.py'
spec = importlib.util.spec_from_file_location('verify_engine_snapshot', SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class EngineSnapshotTests(unittest.TestCase):
    def test_reviewed_snapshot_and_root_only_validator_exist(self):
        self.assertGreater(module.check(ROOT), 80)

    def test_single_modified_blockchain_file_is_detected(self):
        # Test real tampering, not a malformed/incomplete manifest.
        with tempfile.TemporaryDirectory() as temp:
            copy = Path(temp)
            (copy/'ci').mkdir()
            document = json.loads((ROOT/'ci/engine_snapshot.json').read_text())
            shutil.copy2(ROOT/'ci/engine_snapshot.json', copy/'ci/engine_snapshot.json')
            for relative in document['files']:
                destination = copy/'Engine'/relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ROOT/'Engine'/relative, destination)
            native = copy/'Engine/src/bin/spider-root-validate.rs'
            native.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT/'Engine/src/bin/spider-root-validate.rs', native)
            self.assertEqual(module.check(copy), len(document['files']))
            unpinned = copy/'Engine/src/unreviewed.rs'
            unpinned.write_text('// unexpected source')
            with self.assertRaisesRegex(AssertionError, 'unpinned engine source: src/unreviewed.rs'):
                module.check(copy)
            unpinned.unlink()
            (copy/'Engine/src/bft_reactor.rs').write_text('// tampered')
            with self.assertRaisesRegex(AssertionError, 'embedded blockchain drift: src/bft_reactor.rs'):
                module.check(copy)

    def test_source_parity_does_not_replace_root_specific_binary(self):
        native = ROOT/'Engine/src/bin/spider-root-validate.rs'
        self.assertTrue(native.is_file())
        self.assertIn('fn main', native.read_text())


if __name__ == '__main__':
    unittest.main()
