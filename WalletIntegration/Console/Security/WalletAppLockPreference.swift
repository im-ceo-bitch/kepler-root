import Foundation

/// Only the presentation gate. Keychain access control and transaction authentication are independent.
enum WalletAppLockPreference {
    static let key = "spyder.wallet.appLock.enabled.v2"
    private static let migrationKey = "spyder.wallet.appLock.block09.migrated"
    static func launchEnabled(defaults: UserDefaults = .standard) -> Bool {
        if !defaults.bool(forKey: migrationKey) {
            defaults.set(false, forKey: key)
            defaults.set(true, forKey: migrationKey)
        }
        return defaults.bool(forKey: key)
    }
    static func initiallyUnlocked(hasWallet: Bool, enabled: Bool) -> Bool { hasWallet && !enabled }
    static func canResumeWithoutPrompt(wasUnlocked: Bool, enabled: Bool) -> Bool { wasUnlocked && !enabled }
}
