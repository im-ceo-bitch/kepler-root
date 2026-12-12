from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
W = ROOT/'WalletIntegration'
class DualWalletProfiles(unittest.TestCase):
    def test_key_namespaces_and_no_privilege_leak(self):
        vault = (W/'Console/Security/WalletVault.swift').read_text()
        for value in ('com.spyder.wallet.spyder.wallet.v1', 'com.spyder.root.wallet.devnet.seed.v1', 'seedService(profile)', 'if profile == .personal { try registerAccount(id) }'):
            self.assertIn(value, vault)
        ui = (W/'Console/Features/Wallet/RootDualWalletViews.swift').read_text()
        for forbidden in ('RootIdentity.', 'TreasuryVault.', 'RootStore(', 'root.sendSPD', 'WalletLab'):
            self.assertNotIn(forbidden, ui)
        self.assertIn('WalletVault.save(phrase, profile: .rootTesting)', ui)
    def test_profile_store_and_pending_reservations(self):
        store = (W/'Console/SpiderDevnet/SpiderDevnetStore.swift').read_text()
        for value in ('static let personalShared = SpiderDevnetStore(profile: .personal)', 'static let rootTestingShared = SpiderDevnetStore(profile: .rootTesting)', 'profile.pendingKey', 'profile.gatewayService', 'otherStore.pending?.sender == address', 'otherStore.sendingSender == address', 'profile: selectedProfile', 'authContext?.invalidate()', 'pendingUnreadable'):
            self.assertIn(value, store)
        self.assertEqual(store.count('otherStore.pending?.sender == address'), 2)
    def test_shared_spd_ui_uses_certified_store_and_discards_peer_cache(self):
        ui = (W/'Console/Features/Wallet/RootDualWalletViews.swift').read_text()
        for value in ('Picker("Кошелёк"', 'RootTestingWalletView(peers: peers)', 'PersonalWalletWorkspace(peers: peers)', 'peer.matches(genesis:', 'store.send(to: recipient, amountText: amount)', 'peers.clear()', 'peers.forget(.personal)', 'store.retryPending()', 'ownerID == store.walletID'):
            self.assertIn(value, ui)
        self.assertTrue((W/'Tests/WalletDualProfileTests.swift').exists())
