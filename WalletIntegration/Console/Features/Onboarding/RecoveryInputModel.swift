import Foundation

/// Transient input only. This model never persists, logs or sends secret words.
struct RecoveryInputModel {
    private(set) var count = 12
    private(set) var fields = Array(repeating: "", count: 12)

    static func tokens(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    mutating func reset(count: Int = 12) {
        self.count = count == 24 ? 24 : 12
        fields = Array(repeating: "", count: self.count)
    }

    /// A complete paste always replaces all input (including if pasted into field 8).
    /// Reject malformed multiword input without truncation or silently dropping words.
    @discardableResult mutating func paste(_ text: String) -> Bool {
        let parts = Self.tokens(text)
        guard parts.count == 12 || parts.count == 24,
              parts.allSatisfy(Self.isEnglishWordShape) else { return false }
        count = parts.count
        fields = parts
        return true
    }

    @discardableResult mutating func edit(_ text: String, at index: Int) -> Bool {
        guard fields.indices.contains(index) else { return false }
        let parts = Self.tokens(text)
        if parts.count > 1 { return paste(text) }
        guard let word = parts.first else { fields[index] = ""; return true }
        guard Self.isEnglishWordShape(word) else { return false }
        fields[index] = word
        return true
    }

    private static func isEnglishWordShape(_ word: String) -> Bool {
        !word.isEmpty && word.utf8.count <= 16 && word.utf8.allSatisfy { (97...122).contains($0) }
    }
    var filled: Int { fields.filter { !$0.isEmpty }.count }
    var completePhrase: String? { filled == count ? fields.joined(separator: " ") : nil }
}

/// Verification choices are regenerated per creation attempt. Nothing is stored on disk.
struct RecoveryChallenge {
    let positions: [Int]
    let choices: [[String]]
    init?(words: [String], decoys: [String]) {
        guard words.count == 12 || words.count == 24 else { return nil }
        let positions = Array(words.indices.shuffled().prefix(3)).sorted()
        let external = Array(Set(decoys).subtracting(Set(words)))
        guard external.count >= 2 else { return nil }
        self.positions = positions
        self.choices = positions.map { index in
            ([words[index]] + Array(external.shuffled().prefix(2))).shuffled()
        }
    }
    func verifies(_ answers: [String], words: [String]) -> Bool {
        answers.count == positions.count && positions.allSatisfy(words.indices.contains)
            && zip(positions, answers).allSatisfy { words[$0.0] == $0.1 }
    }
}
