import json
import re
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class IntelligencePolicyTests(unittest.TestCase):
    def test_exact_policy_mirror(self):
        policy = json.loads((ROOT / 'Engine/docs/MONETARY_POLICY_1.0.json').read_text())
        swift = (ROOT / 'App/RootDashboardPolicy.swift').read_text()
        for name, key in [('maxAtomic', 'max_supply_atomic'), ('genesisAtomic', 'genesis_supply_atomic'), ('reserveAtomic', 'validator_reserve_atomic')]:
            self.assertEqual(re.search(rf'static let {name}: UInt64 = (\d+)', swift).group(1), policy[key])
        rewards = swift.split('static let rewards: [UInt64] = [', 1)[1].split(']', 1)[0]
        self.assertEqual(re.findall(r'\d+', rewards), policy['annual_reward_budget_atomic'])
        actual = re.findall(r'\.init\(id: "(\w+)", percent: (\d+), atomic: (\d+), years: (\d+), cliff: (\w+)\)', swift)
        expected = [(a['role'], str(a['percent_of_max']), a['amount_atomic'], str(a['vesting_years']), str(a['cliff_years']) if a['cliff_years'] is not None else 'nil') for a in policy['genesis_allocations']]
        expected += [('validators','25',policy['validator_reserve_atomic'],str(policy['validator_reward_years']),'nil')]
        self.assertEqual(actual, expected)
        for name, key in [('validatorFee','validators'),('treasuryFee','treasury'),('burnFee','burn')]:
            self.assertEqual(int(re.search(rf'static let {name} = (\d+)', swift).group(1)), policy['fee_percent'][key])
        self.assertFalse(policy['activation_allowed'])
        self.assertFalse(policy['arbitrary_mint'])
    def test_history_does_not_bypass_network_verification(self):
        store = (ROOT/'App/RootStore.swift').read_text()
        refresh = store.split('func refresh() async {',1)[1].split('private func verifiedStatus',1)[0]
        self.assertLess(refresh.index('try RootNetworkTrust.verify('),refresh.index('recordDashboard(snapshot'))
        self.assertIn('nodeHistory.reset()',refresh)
        self.assertIn('treasuryHistory = nil',refresh)
        lock = store.split('func lock() {',1)[1].split('func connect(',1)[0]
        self.assertIn('nodeHistory.reset()',lock)
        self.assertIn('treasuryHistory = nil',lock)
