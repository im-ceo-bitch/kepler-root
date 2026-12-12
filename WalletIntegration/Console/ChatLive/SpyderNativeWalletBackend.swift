import Foundation

/// The application supplies a real native host, never a legacy HTTP service.
/// Closures must own the same host and close it on cancellation/logout.
struct SpyderNativeCommandChannel: Sendable {
    let command: @Sendable (Data) async throws -> Data
    let close: @Sendable () async -> Void
}

/// Public hints from independent untrusted directory mirrors. Rust independently
/// verifies binding and name ownership. Prekeys travel directly between devices.
struct SpyderNativePeerPlan: Sendable {
    let signedBinding: Data
    let addresses: [String]
}

/// Local hints only: names and identity IDs are never treated as proof of ownership.
/// Storage is scoped to chain, genesis, owner and device by the Apple adapter.
struct SpyderKnownPeer: Codable, Equatable, Sendable {
    let identity: String
    let name: String
    static let limit = 64
    static func decode(_ data: Data, owner: String) throws -> [Self] {
        guard data.count <= 16_384 else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        let items = try JSONDecoder().decode([Self].self, from: data)
        guard items.count <= limit, Set(items.map(\.identity)).count == items.count,
              items.allSatisfy({ item in
                  item.identity != owner && item.identity.utf8.count == 64 &&
                  item.identity.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } &&
                  (try? SpyderMessengerCutoverPolicy.name(item.name, prefix: false)) == item.name
              }) else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        return items
    }
}
@MainActor struct SpyderKnownPeerStore {
    let load: () throws -> Data?
    let save: (Data) throws -> Void
}

@MainActor final class SpyderNativeWalletBackend: SpyderMessengerCandidateBackend {
    typealias PeerDirectory = @MainActor (String, String) async throws -> SpyderNativePeerPlan
    private struct Result<T: Decodable>: Decodable { let ok: Bool; let value: T }
    private struct Empty: Decodable {}
    private struct NameMatch: Decodable {
        struct Record: Decodable { let identity_id: String; let retired_at: UInt64? }
        let name: String; let record: Record
    }
    private struct HistoryPage: Decodable {
        struct Row: Decodable {
            let id: String; let outgoing: Bool; let text: String; let created_ms: UInt64
            let status: Status; let local_read: Bool; let has_attachment: Bool
        }
        enum Status: String, Decodable { case queued, sent, delivered, read }
        let items: [Row]; let next: UInt64?
    }
    private struct Commit: Decodable { let id: String; let committed: Bool }
    private struct Contact { let person: SpyderChatPerson; let transport: String; let handle: String }
    private let channel: SpyderNativeCommandChannel
    private let own: SpyderChatPerson
    private let directory: PeerDirectory
    private var peers: [String: Contact] = [:]
    private var connecting: Set<String> = []
    private let peerStore: SpyderKnownPeerStore?
    private var known: [SpyderKnownPeer] = []
    private var restorationStarted = false
    private var restoration: Task<Void, Never>?
    private var closed = false
    private var watchers: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var watcherTask: Task<Void, Never>?
    private var revision: UInt64?
    #if SPYDER_MESSENGER_V2 && SPYDER_MESSENGER_CALLS
    private var foregroundCalls: SpyderForegroundCalls?
    // One consumer of the native call event stream, tied to this unlock epoch.
    func prepareForegroundCalls(factory: @escaping SpyderForegroundCalls.MediaFactory) throws -> SpyderForegroundCalls {
        try check()
        guard foregroundCalls == nil else { throw SpyderCallBridge.Failure.busy }
        let controller = SpyderForegroundCalls(bridge: SpyderCallBridge(command: channel.command), factory: factory)
        foregroundCalls = controller
        return controller
    }
    func startForegroundCall(identity: String, kind: SpyderCallKind) async throws {
        let c = try contact(identity)
        guard let foregroundCalls else { throw SpyderCallBridge.Failure.unavailable }
        try await foregroundCalls.start(peer: c.transport, kind: kind)
    }
    #endif
    private init(channel: SpyderNativeCommandChannel, own: SpyderChatPerson, peerStore: SpyderKnownPeerStore?, directory: @escaping PeerDirectory) throws {
        self.channel = channel; self.own = own; self.directory = directory; self.peerStore = peerStore
        if let data = try peerStore?.load() { known = try SpyderKnownPeer.decode(data, owner: own.id) }
    }
    private static func hexID(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    private static func object(_ data: Data) throws -> [String: Any] {
        guard !data.isEmpty, data.count <= 128 * 1024,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        return object
    }
    /// Bootstrap inputs must come from trusted enrollment and verified checkpoint
    /// synchronization. This does not generate keys or publish prekey bundles.
    /// On any failure ownership of the channel is relinquished and it is closed.
    static func open(channel: SpyderNativeCommandChannel, name: String, identity: String,
                     evidence: [String], snapshot: String, signedLocal: Data,
                     peerStore: SpyderKnownPeerStore? = nil, directory: @escaping PeerDirectory) async throws -> SpyderNativeWalletBackend {
        do {
            let name = try SpyderMessengerCutoverPolicy.name(name, prefix: false)
            guard hexID(identity) else { throw SpyderMessengerCutoverPolicy.Failure.invalidName }
            let backend = try SpyderNativeWalletBackend(channel: channel, own: person(identity, name), peerStore: peerStore, directory: directory)
            try await backend.ack(["op":"update_chain", "evidence":evidence, "snapshot":snapshot])
            let actual: String = try await backend.call(["op":"resolve", "name":name])
            guard actual == identity else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
            try await backend.ack(["op":"install_local", "identity":identity, "signed":try object(signedLocal)])
            return backend
        } catch { await channel.close(); throw error }
    }
    /// Bootstrap using real read-only proof sources. The signature is created
    /// by the authenticated local device, and Rust verifies consensus enrollment.
    /// No prekey is allocated or published just because the app was opened.
    static func openSynchronized(channel: SpyderNativeCommandChannel, name: String?, identity: String,
                                 sources: [SpyderIdentityProofSource], signedLocal: Data,
                                 signalKey: String, peerStore: SpyderKnownPeerStore? = nil, directory: @escaping PeerDirectory) async throws -> SpyderNativeWalletBackend {
        do {
            guard hexID(identity), !signalKey.isEmpty, signalKey.utf8.count <= 1024,
                  signalKey.utf8.count.isMultiple(of: 2), signalKey.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
            let sync = try SpyderIdentityProofSync(sources: sources, command: channel.command)
            _ = try await sync.synchronize()
            let resolved: String
            if let name { resolved = name } else {
                let payload = try JSONSerialization.data(withJSONObject: ["op":"own_name", "identity":identity])
                let reply = try JSONDecoder().decode(Result<String>.self, from: await channel.command(payload))
                guard reply.ok else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
                resolved = reply.value
            }
            let name = try SpyderMessengerCutoverPolicy.name(resolved, prefix: false)
            let backend = try SpyderNativeWalletBackend(channel: channel, own: person(identity, name), peerStore: peerStore, directory: directory)
            let actual: String = try await backend.call(["op":"resolve", "name":name])
            guard actual == identity else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
            try await backend.ack(["op":"install_local", "identity":identity, "signed":try object(signedLocal)])
            try await backend.ack(["op":"prepare_signal", "identity_key":signalKey])
            return backend
        } catch { await channel.close(); throw error }
    }
    /// Registry refuses installation unless the deliberate candidate build flag
    /// is enabled. The caller must recheck wallet ownership after async startup.
    func register(expectedIdentity: String) throws {
        guard !closed, own.id == expectedIdentity else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
        try SpyderMessengerCandidateRegistry.install(self)
    }
    private static func person(_ id: String, _ label: String) -> SpyderChatPerson {
        SpyderChatPerson(id: id, name: label, username: label + ".spyder")
    }
    private func check() throws {
        guard !closed, !Task.isCancelled else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
    }
    private func response(_ payload: [String: Any]) async throws -> Data {
        try check()
        let result = try await channel.command(JSONSerialization.data(withJSONObject: payload))
        try check()
        return result
    }
    private func call<T: Decodable>(_ payload: [String: Any]) async throws -> T {
        let response = try JSONDecoder().decode(Result<T>.self, from: await self.response(payload))
        guard response.ok else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        return response.value
    }
    private func ack(_ payload: [String: Any]) async throws {
        let bytes = try await response(payload)
        guard let obj = try JSONSerialization.jsonObject(with: bytes) as? [String: Any], obj["ok"] as? Bool == true,
              obj["value"] is NSNull else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
    }
    func profile() async throws -> SpyderChatPerson { try check(); return own }
    func contacts() async throws -> [SpyderChatPerson] {
        try check(); startRestoringContacts(); return peers.values.map(\.person).sorted { $0.id < $1.id }
    }
    /// Retry only known names, using the same verified resolve/binding path as an
    /// explicit connect. A retired/reassigned name is never silently redirected.
    /// Failures preserve hints for a later unlock or manual search.
    private func startRestoringContacts() {
        guard !restorationStarted, !closed else { return }
        restorationStarted = true
        let hints = known
        guard !hints.isEmpty else { return }
        restoration = Task { [weak self] in
            for hint in hints {
                guard let self, !self.closed, !Task.isCancelled else { return }
                if self.peers[hint.identity] != nil || self.connecting.contains(hint.identity) { continue }
                _ = try? await self.connect(name: hint.name, expectedIdentity: hint.identity)
            }
        }
    }
    private func remember(identity: String, name: String) throws {
        guard let peerStore else { return }
        var next = known
        let hint = SpyderKnownPeer(identity: identity, name: name)
        if let index = next.firstIndex(where: { $0.identity == identity }) { next[index] = hint }
        else { next.append(hint) }
        let bytes = try JSONEncoder().encode(next)
        _ = try SpyderKnownPeer.decode(bytes, owner: own.id)
        if next != known { try peerStore.save(bytes); known = next }
    }
    func search(prefix: String) async throws -> [SpyderChatPerson] {
        let prefix = try SpyderMessengerCutoverPolicy.name(prefix, prefix: true)
        let matches: [NameMatch] = try await call(["op":"search", "prefix":prefix, "limit":50])
        var seen: Set<String> = []
        return try matches.prefix(50).compactMap { match in
            let name = try SpyderMessengerCutoverPolicy.name(match.name, prefix: false)
            guard name.hasPrefix(prefix), match.record.retired_at == nil, Self.hexID(match.record.identity_id),
                  match.record.identity_id != own.id, seen.insert(match.record.identity_id).inserted else { return nil }
            return Self.person(match.record.identity_id, name)
        }
    }
    func connect(name input: String, expectedIdentity: String?) async throws -> SpyderChatPerson {
        let name = try SpyderMessengerCutoverPolicy.name(input, prefix: false)
        let identity: String = try await call(["op":"resolve", "name":name])
        guard Self.hexID(identity), identity != own.id, expectedIdentity == nil || expectedIdentity == identity,
              connecting.insert(identity).inserted else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
        defer { connecting.remove(identity) }
        let plan = try await directory(name, identity)
        try check()
        guard plan.addresses.count <= 16, plan.addresses.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 512 }) else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        let transport: String = try await call(["op":"install_peer", "name":name, "identity":identity, "signed":try Self.object(plan.signedBinding)])
        guard !transport.isEmpty, transport.utf8.count <= 128, peers[identity].map({ $0.transport == transport }) ?? true else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
        for address in plan.addresses {
            try Task.checkCancellation()
            _ = try? await ack(["op":"address", "peer":transport, "address":address])
        }
        try Task.checkCancellation()
        let localName = try SpyderMessengerCutoverPolicy.name(own.username ?? "", prefix: false)
        try await SpyderPrekeyWait.untilReady {
            try await self.call(["op":"ensure_session", "peer":transport, "local_name":localName])
        }
        let handle: String = try await call(["op":"conversation", "peer":transport])
        guard !handle.isEmpty, handle.utf8.count <= 256, peers[identity].map({ $0.handle == handle }) ?? true else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
        let person = Self.person(identity, name)
        try check(); try remember(identity: identity, name: name)
        peers[identity] = Contact(person: person, transport: transport, handle: handle)
        notify(); return person
    }
    private func contact(_ peer: String) throws -> Contact {
        try check(); guard let c = peers[peer] else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }; return c
    }
    /// Trusted local provisioning only. Never pass a public directory response here.
    /// Rust validates exact peer, node pins and capabilities, and seals the plan in SQLite.
    func importMailboxPlan(_ data: Data, for peer: String) async throws {
        let c = try contact(peer)
        guard data.count <= 32_768, let plan = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              plan["peer"] as? String == c.transport else { throw SpyderMessengerCutoverPolicy.Failure.contextChanged }
        try await ack(["op":"import_mailbox_plan", "plan":plan])
    }
    private func rows(_ peer: String, pages: Int) async throws -> [HistoryPage.Row] {
        let c = try contact(peer)
        var before: UInt64?; var result: [HistoryPage.Row] = []; var seen: Set<String> = []
        for _ in 0..<pages {
            var payload: [String: Any] = ["op":"history_local", "handle":c.handle, "limit":32]
            if let before { payload["before"] = before }
            let page: HistoryPage = try await call(payload)
            guard page.items.count <= 32 else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
            for row in page.items where seen.insert(row.id).inserted { result.append(row) }
            guard let next = page.next else { break }
            guard next > 0, before.map({ next < $0 }) ?? true else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
            before = next
        }
        return result
    }
    private func model(_ row: HistoryPage.Row, peer: String) -> SpyderServerMessage {
        let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = format.string(from: Date(timeIntervalSince1970: Double(row.created_ms) / 1000))
        // Receipt timestamps are not exposed by the current journal ABI. Empty
        // strings indicate presence of a receipt only; never invent a timestamp.
        let delivered = row.outgoing && (row.status == .delivered || row.status == .read)
        let read = row.outgoing ? row.status == .read : row.local_read
        return SpyderServerMessage(id: row.id, client_id: row.id, sender_id: row.outgoing ? own.id : peer,
            recipient_id: row.outgoing ? peer : own.id, text: row.has_attachment ? "Вложение (пока недоступно)" : row.text,
            created_at: date, delivered_at: delivered ? "" : nil, read_at: read ? "" : nil, verified: true,
            queued: row.outgoing && row.status == .queued)
    }
    func history(peer: String) async throws -> [SpyderServerMessage] {
        try await rows(peer, pages: 8).reversed().map { model($0, peer: peer) }
    }
    func conversations() async throws -> [SpyderConversationSummary] {
        var output: [SpyderConversationSummary] = []
        for person in try await contacts() {
            let rows = try await rows(person.id, pages: 8)
            let last = rows.first.map { model($0, peer: person.id) }
            output.append(SpyderConversationSummary(peer: person, preferences: .init(muted: false, hidden: false),
                last_message: nil, unread_count: rows.filter { !$0.outgoing && !$0.local_read }.count,
                online: false, typing: false, nativeLastMessage: last))
        }
        return output
    }
    func send(peer: String, text: String, clientID: String) async throws {
        let c = try contact(peer)
        let commit: Commit = try await call(["op":"send", "peer":c.transport, "text":text, "client_id":clientID])
        guard commit.committed, !commit.id.isEmpty else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        notify()
    }
    // Pilot attachment API, intentionally not enabled in the existing composer.
    // A retry MUST use the same 32-character lowercase client ID and bytes.
    enum AttachmentKind: String, Codable { case photo, video, document, voice }
    struct AttachmentProgress: Decodable { let missing: Int; let pending: Bool }
    private struct AttachmentExport: Decodable { let filename: String; let mime: String; let kind: AttachmentKind; let data_hex: String }
    func sendAttachment(peer: String, clientID: String, kind: AttachmentKind, filename: String, mime: String, data: Data, caption: String? = nil) async throws -> String {
        let c = try contact(peer)
        guard !data.isEmpty, data.count <= 1_048_576, clientID.utf8.count == 32,
              clientID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        var payload: [String: Any] = ["op":"send_attachment", "peer":c.transport, "client_id":clientID, "kind":kind.rawValue, "filename":filename, "mime":mime, "data_hex":data.map { String(format: "%02x", $0) }.joined()]
        if let caption { payload["caption"] = caption }
        let commit: Commit = try await call(payload)
        guard commit.committed, !commit.id.isEmpty else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        notify(); return commit.id
    }
    func fetchAttachment(peer: String, id: String) async throws -> AttachmentProgress {
        let progress: AttachmentProgress = try await call(["op":"fetch_attachment", "peer":try contact(peer).transport, "id":id])
        guard (0...32).contains(progress.missing), progress.pending == (progress.missing > 0) else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        return progress
    }
    func exportAttachment(peer: String, id: String, outgoing: Bool) async throws -> (filename: String, mime: String, kind: AttachmentKind, data: Data) {
        let result: AttachmentExport = try await call(["op":"export_attachment", "peer":try contact(peer).transport, "id":id, "outgoing":outgoing])
        let hex = Array(result.data_hex.utf8)
        guard !hex.isEmpty, hex.count <= 2_097_152, hex.count.isMultiple(of: 2) else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        func nibble(_ b: UInt8) throws -> UInt8 {
            if (48...57).contains(b) { return b-48 }; if (97...102).contains(b) { return b-87 }; throw SpyderMessengerCutoverPolicy.Failure.unavailable
        }
        var data = Data(capacity: hex.count/2)
        for i in stride(from: 0, to: hex.count, by: 2) { data.append(try (nibble(hex[i]) << 4) | nibble(hex[i+1])) }
        return (result.filename, result.mime, result.kind, data)
    }
    func markRead(peer: String, ids: Set<String>) async throws {
        let c = try contact(peer)
        let incoming = Set(try await rows(peer, pages: 8).filter { !$0.outgoing && !$0.local_read }.map(\.id))
        let targets = ids.intersection(incoming).sorted()
        for id in targets { try await ack(["op":"mark_read", "peer":c.transport, "id":id]) }
        if !targets.isEmpty { notify() }
    }
    func typing(peer: String, active: Bool) async throws {
        try await ack(["op":"typing", "peer":try contact(peer).transport, "active":active])
    }
    func presence(active: Bool) async throws {
        try check()
        for c in Array(peers.values) { try await ack(["op":"presence", "peer":c.transport, "online":active]) }
    }
    private func notify() { for c in watchers.values { c.yield(()) } }
    func changes() -> AsyncStream<Void> {
        guard !closed else { return AsyncStream { $0.finish() } }
        let token = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        watchers[token] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.removeWatcher(token) } }
        continuation.yield(())
        if watcherTask == nil {
            // Local ABI revision polling only, not HTTP polling. A native event
            // callback can replace this without changing the Wallet contract.
            watcherTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { break }
                    guard let self, !self.closed else { break }
                    do {
                        let revision: UInt64 = try await self.call(["op":"changes"])
                        if self.revision != revision { self.revision = revision; self.notify() }
                    } catch { if self.closed || Task.isCancelled { break } }
                }
            }
        }
        return stream
    }
    private func removeWatcher(_ token: UUID) {
        watchers.removeValue(forKey: token)
        if watchers.isEmpty { watcherTask?.cancel(); watcherTask = nil }
    }
    func lock() {
        guard !closed else { return }; closed = true
        #if SPYDER_MESSENGER_V2 && SPYDER_MESSENGER_CALLS
        foregroundCalls?.shutdown(); foregroundCalls = nil
        #endif
        restoration?.cancel(); restoration = nil; known.removeAll()
        watcherTask?.cancel(); watcherTask = nil
        for c in watchers.values { c.finish() }; watchers.removeAll(); peers.removeAll(); connecting.removeAll()
        let channel = self.channel
        Task { await channel.close() }
    }
}
