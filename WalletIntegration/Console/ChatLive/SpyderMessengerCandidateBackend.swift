import Foundation

/// Application-side contract for the future native Rust provider. This is NOT
/// a network implementation. The provider must expose only verified identity
/// records, committed messages and authenticated receipts; no legacy server
/// token, wallet mnemonic, private payment key, or endpoint belongs here.
@MainActor protocol SpyderMessengerCandidateBackend: AnyObject {
    func profile() async throws -> SpyderChatPerson
    func contacts() async throws -> [SpyderChatPerson]
    func conversations() async throws -> [SpyderConversationSummary]
    func search(prefix: String) async throws -> [SpyderChatPerson]
    func connect(name: String, expectedIdentity: String?) async throws -> SpyderChatPerson
    func history(peer: String) async throws -> [SpyderServerMessage]
    /// Must return only after durable commit. clientID must be idempotent
    /// across retry; a queued message must remain queued in the UI.
    func send(peer: String, text: String, clientID: String) async throws
    func markRead(peer: String, ids: Set<String>) async throws
    func typing(peer: String, active: Bool) async throws
    func presence(active: Bool) async throws
    /// Each caller gets its own bounded subscription. Events contain no text.
    func changes() -> AsyncStream<Void>
    /// Must stop work and clear decrypted data, keys and event subscriptions.
    func lock()
}

@MainActor enum SpyderMessengerCandidateRegistry {
    // No default/stub backend: building without an actual
    // native provider fails closed. Production registration is a release gate.
    private(set) static var provider: (any SpyderMessengerCandidateBackend)?
    private static var pending: UUID?
    static func install(_ backend: any SpyderMessengerCandidateBackend) throws {
        guard SpyderMessengerCutoverPolicy.nativeLinked, provider == nil, pending == nil else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        provider = backend
    }
    static func require() throws -> any SpyderMessengerCandidateBackend {
        guard SpyderMessengerCutoverPolicy.nativeLinked, let provider else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        return provider
    }
    /// Provision exactly one candidate for the current unlocked Wallet context.
    /// A lock/profile change invalidates the ticket even while startup is suspended.
    /// Never install a late result or replace another active provider.
    static func provision(expectedIdentity: String,
                          stillUnlocked: @escaping @MainActor () -> Bool,
                          create: @MainActor () async throws -> any SpyderMessengerCandidateBackend) async throws -> any SpyderMessengerCandidateBackend {
        guard SpyderMessengerCutoverPolicy.nativeLinked, provider == nil, pending == nil,
              stillUnlocked(), !Task.isCancelled else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        let ticket = UUID(); pending = ticket
        defer { if pending == ticket { pending = nil } }
        let backend = try await create()
        do {
            guard pending == ticket, provider == nil, stillUnlocked(), !Task.isCancelled else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
            let profile = try await backend.profile()
            guard profile.id == expectedIdentity, pending == ticket, provider == nil,
                  stillUnlocked(), !Task.isCancelled else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
            provider = backend; pending = nil
            return backend
        } catch { backend.lock(); throw error }
    }
    static func lock() { pending = nil; provider?.lock(); provider = nil }
}
