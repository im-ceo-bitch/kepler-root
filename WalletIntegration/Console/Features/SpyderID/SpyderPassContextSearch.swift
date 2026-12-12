import Foundation

/// Chat navigation is local. Model output cannot select arbitrary IDs or reveal secrets.
enum PassContextSearch {
    enum FollowUp: Equatable {
        case position(Int), narrow(String), previous
    }
    enum Outcome: Equatable {
        case records([UUID]), unavailable, noContext
    }
    static let limit = 20

    static func followUp(_ text: String) -> FollowUp? {
        guard text.utf8.count <= 500 else { return nil }
        let normalized = PassLanguage.normalize(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let words = PassLanguage.tokens(normalized, limit: 24)
        let noise: Set<String> = ["открой", "покажи", "выбери", "найди", "мне", "пожалуйста", "теперь", "а", "и", "запись", "аккаунт", "вариант", "из", "списка", "open", "show", "select", "please", "the", "item", "account", "result", "number", "option", "menga", "och", "ko'rsat", "korsat", "ko", "rsat", "iltimos"]
        let core = words.filter { !noise.contains($0) }
        let ordinals: [[String]] = [
            ["первый", "первую", "первая", "первое", "first", "birinchi"],
            ["второй", "вторую", "вторая", "второе", "second", "ikkinchi"],
            ["третий", "третью", "третья", "третье", "third", "uchinchi"],
            ["четвертый", "четвертую", "четвертая", "fourth", "tortinchi"],
            ["пятый", "пятую", "пятая", "fifth", "beshinchi"]
        ]
        if core.count == 1, let value = core.first {
            if let i = ordinals.firstIndex(where: { $0.contains(value) }) { return .position(i + 1) }
            if let i = Int(value), (1...limit).contains(i) { return .position(i) }
            if ["его", "ее", "это", "it", "that", "uni"].contains(value), words.count > 1 { return .previous }
        }
        // Narrowing is intentionally explicit; an unrelated new search must not inherit old constraints.
        for prefix in ["только ", "а только ", "покажи только ", "из них только ", "only ", "show only ", "faqat "] where normalized.hasPrefix(prefix) {
            let query = String(normalized.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !PassLanguage.query(query).words.isEmpty { return .narrow(query) }
        }
        return nil
    }

    static func resolve(_ followUp: FollowUp, previous: [UUID], records: [SpyderIDRecord]) -> Outcome {
        guard !previous.isEmpty else { return .noContext }
        // Preserve historical ordering even when an item has since been deleted.
        let current = Set(records.map(\.id))
        switch followUp {
        case .position(let index):
            guard index > 0, index <= previous.count, current.contains(previous[index - 1]) else { return .unavailable }
            return .records([previous[index - 1]])
        case .previous:
            guard previous.count == 1 else { return .noContext }
            return current.contains(previous[0]) ? .records(previous) : .unavailable
        case .narrow(let query):
            let allowed = Set(previous)
            let matches = Set(PassSearch.results(records.filter { allowed.contains($0.id) }, query: query).map(\.id))
            return .records(previous.filter { matches.contains($0) })
        }
    }

    static func scopedRecords(_ records: [SpyderIDRecord], previous: [UUID]) -> [SpyderIDRecord] {
        let allowed = Set(previous)
        return records.filter { allowed.contains($0.id) }
    }

    struct Result: Equatable { let ids: [UUID]; let total: Int; let rewritten: Bool; let dateFiltered: Bool }
    static func search(_ records: [SpyderIDRecord], original: String, rewrite: String? = nil, allowRewrite: Bool = false, now: Date = Date(), calendar: Calendar = .current, semantic: (([SpyderIDRecord], String) -> [SpyderIDRecord])? = nil) -> Result {
        guard original.count <= 500 else { return result([], rewritten: false) }
        let parsed = PassLanguage.query(original, now: now, calendar: calendar)
        let exact = PassSearch.results(records, parsed: parsed)
        if !exact.isEmpty { return result(exact, rewritten: false, dateFiltered: parsed.interval != nil) }
        // Only an explicitly reviewed, unchanged cloud input may use a model rewrite.
        // Auto-generated public descriptors intentionally omit private project/account details.
        guard allowRewrite, let rewrite, !rewrite.isEmpty else { return result([], rewritten: false, dateFiltered: parsed.interval != nil) }
        let suggested = PassLanguage.query(rewrite, now: now, calendar: calendar)
        guard !suggested.words.isEmpty else { return result([], rewritten: false, dateFiltered: parsed.interval != nil) }
        // Preserve recognized service/category modifiers and explicit project labels.
        // Unrecognized phrasing is eligible only after review and results are labelled suggestions.
        var anchors = PassLanguage.anchors(parsed)
        if let project = PassIntelligencePolicy.projectHint(original) {
            anchors += PassLanguage.query(project, now: now, calendar: calendar).words
        }
        let combined = PassLanguage.Query(words: Array(Set(anchors + suggested.words)).sorted(), interval: parsed.interval ?? suggested.interval)
        let refined = PassSearch.results(records, parsed: combined)
        if !refined.isEmpty { return result(refined, rewritten: true, dateFiltered: combined.interval != nil) }
        // Optional on-device semantic ranking is restricted to records matching all
        // original anchors and the date. It is never a source of credential values.
        if let semantic, !anchors.isEmpty {
            let anchored = PassSearch.results(records, parsed: .init(words: anchors, interval: combined.interval))
            let allowed = Set(anchored.map(\.id))
            let suggestions = semantic(anchored, rewrite).filter { allowed.contains($0.id) }
            return result(suggestions, rewritten: true, dateFiltered: combined.interval != nil)
        }
        return result([], rewritten: true, dateFiltered: combined.interval != nil)
    }
    private static func result(_ matches: [SpyderIDRecord], rewritten: Bool, dateFiltered: Bool = false) -> Result {
        Result(ids: Array(matches.prefix(limit).map(\.id)), total: matches.count, rewritten: rewritten, dateFiltered: dateFiltered)
    }
}
