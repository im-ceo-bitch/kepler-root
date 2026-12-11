import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

class RootDashboardPolicyTests(unittest.TestCase):
    def test_read_only_display_matches_approved_policy(self):
        policy = json.loads((ROOT / 'Engine/docs/MONETARY_POLICY_1.0.json').read_text())
        swift = (ROOT / 'App/RootDashboardPolicy.swift').read_text()
        for name, key in [('maxSupply', 'max_supply_atomic'), ('genesis', 'genesis_supply_atomic'), ('reserve', 'validator_reserve_atomic')]:
            whole, fraction = divmod(int(policy[key]), 10**9)
            text = f'{whole:,}'.replace(',', ' ')
            if fraction:
                text += ',' + f'{fraction:09d}'.rstrip('0')
            self.assertEqual(re.search(rf'static let {name} = "([^"]+)"', swift).group(1), text)
        self.assertEqual(int(policy['genesis_supply_atomic']) + int(policy['validator_reserve_atomic']), int(policy['max_supply_atomic']))
        self.assertEqual(policy['status'], 'APPROVED_POLICY_NOT_ACTIVATED')

    def test_dashboard_sampling_is_after_network_verification(self):
        store = (ROOT / 'App/RootStore.swift').read_text()
        refresh = store.split('    func refresh() async {', 1)[1].split('    private func verifiedStatus', 1)[0]
        self.assertLess(refresh.index('try RootNetworkTrust.verify('), refresh.index('recordDashboard(snapshot'))
        self.assertIn('dashboardHistory.reset()', refresh)
        self.assertIn('dashboardHistory.reset()', store.split('    func lock() {', 1)[1].split('    func connect(', 1)[0])
