"""Regression: music stays rolled back while Root builds normally."""
from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
class MusicRollbackTests(unittest.TestCase):
    def test_root_scene_entry(self):
        entry=(ROOT/'App/SpyderRootApp.swift').read_text()
        self.assertIn('RootScene()',entry)
        self.assertNotIn('RootMusicWorkspace',entry)
    def test_music_excluded_in_both_targets(self):
        spec=(ROOT/'project.yml').read_text()
        for section in ('  SpyderRootIOS:', '  SpyderRootMac:'):
            index=spec.index(section)
            until=spec.find('  SpyderRoot',index+len(section))
            body=spec[index:until if until!=-1 else None]
            self.assertIn('      - path: App',body)
            self.assertIn("          - 'Music/**'",body)
            self.assertIn("          - 'RootMusicWorkspace.swift'",body)
    def test_rust_validator_format(self):
        src=(ROOT/'Engine/src/bin/spider-root-validate.rs').read_text()
        self.assertIn('use spider_chain::{\n    consensus::{Validator, ValidatorSet},\n    ledger::{Genesis, Ledger},\n};',src)
        self.assertIn('struct Input {\n    genesis: Genesis,\n    members: Vec<Validator>,\n}',src)
        self.assertIn('    let mut text = String::new();\n    io::stdin()',src)
        self.assertIn('    println!(\n',src)
if __name__=='__main__': unittest.main()
