import Foundation

/// Profiles share executable code, not signing keys, gateway credentials or journals.
/// The personal profile deliberately retains its deployed storage identifiers.
enum WalletProfile: String, CaseIterable, Identifiable, Sendable {
    case rootTesting, personal
    var id: String { rawValue }
    var title: String { self == .rootTesting ? "Root Wallet" : "Spider Wallet" }
    var other: Self { self == .rootTesting ? .personal : .rootTesting }
    var devnetPrefix: String { self == .rootTesting ? "spyder.root.wallet.devnet.v1" : "spyder.devnet.v1" }
    var gatewayService: String { self == .rootTesting ? "com.spyder.root.wallet.devnet.gateway.v1" : "com.spyder.wallet.devnet.gateway.v1" }
    var configurationKey: String { devnetPrefix + ".configuration" }
    var pendingKey: String { devnetPrefix + ".pending" }
}

/// An explicitly shared public address is only a recipient suggestion, not an authorization.
struct WalletPeerAddress: Equatable {
    let address: String
    let genesis: String
    func matches(genesis expected: String?, sender: String?) -> Bool {
        guard let expected, let sender else { return false }
        return genesis.lowercased() == expected.lowercased() && address != sender
    }
}
