import Foundation

/// Ephemeral review sandbox. No storage, wallet keys, accounts, or network dependencies.
struct SpyderReviewDemoModel {
    struct Entry: Identifiable, Equatable {
        let id: UUID
        var title: String
        var username: String
        var password: String
        init(id: UUID = UUID(), title: String, username: String, password: String) {
            self.id = id; self.title = title; self.username = username; self.password = password
        }
    }
    struct Event: Identifiable {
        let id = UUID()
        let amount: Decimal
    }
    struct Message: Identifiable {
        let id = UUID()
        let text: String
        let outgoing: Bool
    }
    private(set) var balance: Decimal = 1250
    private(set) var events: [Event] = []
    private(set) var entries = [Entry(title: "Google", username: "review@example.invalid", password: "Demo-only-123!"), Entry(title: "GitHub", username: "review-demo", password: "Demo-only-456!")]
    private(set) var messages = [Message(text: "Welcome to the local demo. No messages leave this device.", outgoing: false)]
    private(set) var username = "review-demo"
    mutating func transfer(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(of: #"^[0-9]{1,8}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), amount > 0, amount <= balance else { return false }
        balance -= amount; events.insert(Event(amount: amount), at: 0); return true
    }
    mutating func receiveSample() { balance += 25; events.insert(Event(amount: -25), at: 0) }
    mutating func save(_ entry: Entry) -> Bool {
        guard !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !entry.username.isEmpty, !entry.password.isEmpty else { return false }
        if let index = entries.firstIndex(where: { $0.id == entry.id }) { entries[index] = entry }
        else { entries.append(entry) }; return true
    }
    mutating func delete(_ id: UUID) { entries.removeAll { $0.id == id } }
    func search(_ query: String) -> [Entry] {
        var term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["найди мой пароль от ", "найди пароль от ", "покажи пароль от ", "find my password for ", "find password for "] where term.lowercased().hasPrefix(prefix) {
            term = String(term.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return entries.filter { term.isEmpty || ($0.title + " " + $0.username).localizedCaseInsensitiveContains(term) }
    }
    mutating func rename(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^[a-zA-Z0-9_-]{3,32}$"#, options: .regularExpression) != nil else { return false }
        username = value; return true
    }
    mutating func send(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 500 else { return false }
        messages.append(Message(text: value, outgoing: true)); return true
    }
}
