import Foundation

/// Pure UI policy. A pending navigation request never grants access to a wallet.
/// Only a matching authenticated derivation may complete the request.
enum WalletNetworkPresentation {
    static func canOpen(requestedWalletID: String?, activeWalletID: String,
                        verifiedWalletID: String?, verified: Bool, unlocked: Bool, visible: Bool) -> Bool {
        guard let requestedWalletID, let verifiedWalletID else { return false }
        return !activeWalletID.isEmpty && requestedWalletID == activeWalletID &&
            verifiedWalletID == activeWalletID && verified && unlocked && visible
    }
}
