from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
class RootWalletIntegration(unittest.TestCase):
    def test_wallet_is_independent_tab(self):
        app = (ROOT/'App/SpyderRootApp.swift').read_text()
        self.assertIn('case wallet = "Wallet"', app)
        self.assertIn('[.overview, .network, .treasury, .wallet, .validators, .connection]', app)
        self.assertIn('if mobileSection == .wallet { RootWalletWorkspace() }', app)
        self.assertNotIn('SpyderOSLabLauncher.present(', app)
        overview=app.split('private var overview: some View',1)[1].split('private var ',1)[0]
        self.assertNotIn('RootEngineeringWorkspaces', overview)
    def test_key_and_lifecycle_separation(self):
        app=(ROOT/'WalletIntegration/RootWalletWorkspace.swift').read_text()
        for token in ('WalletAccess.rootShared', 'WalletChainStore()', 'WalletUSDTTransferStore.rootShared', 'SpiderDevnetStore.personalShared', 'WalletOnboardingView()', 'WalletUnlockView()', 'WalletHomeView(', 'WalletSendFlowView(', 'WalletReceiveView(', 'access.suspendForBackground()', 'transfers.cancelAuthorization()', 'access.lock()', 'guard phase == .active, ready'):
            self.assertIn(token, app)
        for forbidden in ('root.enter(', 'root.sendSPD(', 'TreasuryVault.read(', 'RootIdentity.key(', 'transfers.announce(', 'chat.refresh(', 'registerForRemoteNotifications', 'SpyderPayRootView(', 'SpyderIDVisualPreview('):
            self.assertNotIn(forbidden, app)
        wallet=(ROOT/'WalletIntegration/Console/Security/WalletVault.swift').read_text()
        self.assertIn('com.spyder.wallet.spyder.wallet.v1', wallet)
        self.assertNotIn('com.spyder.root.owner.v1', wallet)
        self.assertNotIn('com.spyder.root.treasury.v1', wallet)
    def test_project_wires_ios_only(self):
        project=(ROOT/'project.yml').read_text()
        ios,mac=project.split('  SpyderRootMac:',1)
        for token in ('WalletIntegration/Console', 'WalletIntegration/Shared/SpyderID','WalletIntegration/RootWalletWorkspace.swift','product: WalletCore','product: WalletCoreSwiftProtobuf','SpyderRootWalletTests'):
            self.assertIn(token,ios)
        self.assertNotIn('WalletIntegration',mac)
        self.assertEqual(ios,(ROOT/'project-ios.yml').read_text())
        self.assertEqual(project,(ROOT/'project-lab.yml').read_text())
        self.assertFalse((ROOT/'WalletIntegration/Console/ConsoleApp.swift').exists())
        self.assertFalse((ROOT/'WalletIntegration/Console/WalletRootView.swift').exists())
        self.assertFalse((ROOT/'WalletIntegration/Console/Resources/Assets.xcassets/AppIcon.appiconset').exists())
    def test_financial_core_present(self):
        base=ROOT/'WalletIntegration/Console/WalletCore'
        for file in ('WalletEVMOfflineSigner.swift','WalletTronSigning.swift','WalletNativeTransferSigning.swift','WalletMultichainSigning.swift','WalletUSDTTransferJournal.swift','WalletPublicAssets.swift','WalletCatalogStore.swift','WalletAddressBook.swift','WalletRecoveryProbe.swift'):
            self.assertTrue((base/file).is_file(),file)
        self.assertTrue((ROOT/'WalletIntegration/Console/SpiderDevnet/SpiderCertifiedWalletClient.swift').is_file())
        self.assertTrue((ROOT/'WalletIntegration/Tests/WalletProductionRecoveryTests.swift').is_file())
        onboarding=(ROOT/'WalletIntegration/Console/Features/Onboarding/WalletOnboardingView.swift').read_text()
        self.assertIn('identityEligible = false',onboarding)
        self.assertIn('Импорт кошелька · 12 или 24 слова',onboarding)
        self.assertNotIn('Button("Создать Spyder ID")',onboarding)

    def test_wallet_lifetime_keeps_single_transaction_owner(self):
        workspace = (ROOT/'WalletIntegration/RootWalletWorkspace.swift').read_text()
        access = (ROOT/'WalletIntegration/Console/Security/WalletVault.swift').read_text()
        transfers = (ROOT/'WalletIntegration/Console/WalletCore/WalletUSDTTransferStore.swift').read_text()
        self.assertIn('static let rootShared = WalletAccess()', access)
        self.assertIn('static let rootShared = WalletUSDTTransferStore()', transfers)
        self.assertIn('@ObservedObject private var access = WalletAccess.rootShared', workspace)
        self.assertIn('@ObservedObject private var transfers = WalletUSDTTransferStore.rootShared', workspace)
        self.assertNotIn('private var transfers = WalletUSDTTransferStore()', workspace)
        disappearing = workspace.split('.onDisappear {', 1)[1].split('.overlay {', 1)[0]
        self.assertIn('access.suspendForBackground()', disappearing)
        self.assertIn('resetSnapshots()', disappearing)
