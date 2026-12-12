import Foundation

// UI-independent policy: an edit may never recreate a record that vanished after it was opened.
enum SpyderVaultEditPolicy {
    static func permits(replacing: Bool, exists: Bool, unchanged: Bool, knownLocally: Bool) -> Bool {
        if replacing { return exists && unchanged }
        return !exists && !knownLocally
    }
}

enum SpyderVaultSearch {
    static func accountTerm(_ input: String) -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["найди мой пароль от ", "найди пароль от ", "покажи пароль от ", "find my password for ", "find password for "] {
            if value.lowercased().hasPrefix(prefix) { return String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return value
    }
    static func matches(_ query: String, fields: [String]) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(term) }
    }
}
