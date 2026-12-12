import Foundation

struct PassChatTurn: Codable, Identifiable, Equatable {
    var id = UUID()
    var request: String
    var reply: String
    var records: [UUID] = []
    // Only explicitly approved cloud input may be reused in context.
    var cloudInput: String? = nil
    var cloudReply: String? = nil
    var presentation: PassChatPlan.Presentation? = nil
    var card: PassResponseCard? = nil
}
struct PassChatThread: Codable, Identifiable, Equatable {
    var id = UUID()
    var modified = Date()
    var turns: [PassChatTurn] = []
}
struct PassChatArchive: Codable {
    var version = 1
    var threads: [PassChatThread] = []
    @discardableResult mutating func put(_ thread: PassChatThread) throws -> Bool {
        guard thread.turns.count <= 500 else { throw PassChatGPTError(code: "HISTORY_LIMIT") }
        if let index = threads.firstIndex(where: { $0.id == thread.id }) {
            var merged = threads[index]
            var ids = Set(merged.turns.map(\.id))
            let additions = thread.turns.filter { ids.insert($0.id).inserted }
            guard !additions.isEmpty else { return false }
            merged.turns.append(contentsOf: additions)
            guard merged.turns.count <= 500 else { throw PassChatGPTError(code: "HISTORY_LIMIT") }
            merged.modified = max(merged.modified, thread.modified); threads[index] = merged
        }
        else {
            guard threads.count < 100, Set(thread.turns.map(\.id)).count == thread.turns.count else { throw PassChatGPTError(code: "HISTORY_LIMIT") }
            threads.append(thread)
        }
        return true
    }
}
