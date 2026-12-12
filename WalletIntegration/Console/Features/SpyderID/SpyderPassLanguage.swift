import Foundation

// Deterministic, bounded multilingual retrieval. No model downloads, persistent index or secret fields.
enum PassLanguage {
    enum CaptureKind: String { case account, secret, document, note }
    struct Capture: Equatable { let kind: CaptureKind; let title: String; let category: String }
    struct Query {
        let words: [String]
        let interval: DateInterval?
    }
    private static let concepts: [[String]] = [
        ["парол", "password", "parol"], ["ключ", "token", "api", "key", "kalit"],
        ["паспорт", "passport", "pasport", "identity"], ["договор", "контракт", "contract", "agreement", "shartnoma"],
        ["документ", "document", "hujjat", "pdf", "скан", "scan"], ["фото", "photo", "image", "rasm", "картин"],
        ["заметк", "note", "eslatma"], ["депло", "deploy", "deployment", "развертыван"],
        ["seed", "мнемони", "recovery", "восстановлен", "сид", "приватный", "private", "сидфраз", "seedphrase"],
        ["аккаунт", "account", "login", "учетн", "логин", "hisob"], ["виз", "visa"],
        ["регистрац", "registration", "ro'yxat", "royxat"], ["бэкенд", "бекенд", "backend", "server", "сервер"],
        ["github", "гитхаб", "гитгаб", "githab", "gitub", "githb"], ["google", "гугл", "gmail"],
        ["cloudflare", "клаудфлер", "клаудфлэр"], ["telegram", "телеграм"],
        ["spider", "spyder", "спайдер"], ["рабоч", "work", "business", "ish"],
        ["личн", "personal", "shaxsiy"], ["цитат", "quote", "iqtibos"],
        ["кошелек", "кошельк", "wallet", "hamyon"], ["проект", "project", "loyiha"],
        ["скриншот", "screenshot", "скрин"], ["старый", "старое", "старого", "old", "previous", "eski"]
    ]
    private static let filler: Set<String> = ["я","найди","найти","покажи","открой","где","мне","мой","моя","мои","мою","мое","моего","который","которую","которые","сохранил","сохранял","сохраненный","для","по","от","в","на","с","и","это","этот","тот","find","show","open","my","the","for","of","from","in","a","an","i","saved","which","that","me","top","topib","ber","mening","uchun","va","iltimos", "что", "какие", "какой", "какая", "все", "всё", "всех", "сохраняла", "сохранила", "можешь", "можно", "пожалуйста", "показать", "what", "which", "all", "could", "can", "you", "please", "did", "barcha", "hamma", "qayerda", "qaysi", "menga", "saqlagan", "qidir", "qidirib", "och", "откройте", "записи", "запись", "items", "records", "отправлял", "отправил", "отправляла", "sent", "added", "добавлял", "добавил", "saqladim", "yuborgan", "найденные"]
    static func normalize(_ input: String) -> String {
        input.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
    }
    static func tokens(_ input: String, limit: Int = 128) -> [String] {
        normalize(input).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(limit).map(String.init)
    }
    private static func concept(_ token: String) -> Int? {
        concepts.firstIndex { group in group.contains { token == $0 || ($0.count >= 3 && token.hasPrefix($0)) } }
    }
    static func query(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> Query {
        var clean = normalize(String(input.prefix(500)))
        for phrase in ["24 слова", "24 слов", "24 words", "24 ta so’z", "24 ta so'z", "seed-фраза", "seed фраза", "сид-фраза", "сид фраза", "recovery phrase"] {
            clean = clean.replacingOccurrences(of: phrase, with: " recovery ")
        }
        var interval: DateInterval?
        let periods: [(String, Calendar.Component, Int)] = [
            ("в прошлом месяце", .month, -1), ("last month", .month, -1), ("o'tgan oy", .month, -1),
            ("вчера", .day, -1), ("yesterday", .day, -1), ("kecha", .day, -1),
            ("сегодня", .day, 0), ("today", .day, 0), ("bugun", .day, 0), ("на этой неделе", .weekOfYear, 0), ("this week", .weekOfYear, 0), ("shu hafta", .weekOfYear, 0),
            ("на прошлой неделе", .weekOfYear, -1), ("last week", .weekOfYear, -1), ("o'tgan hafta", .weekOfYear, -1),
            ("неделю назад", .day, -7), ("a week ago", .day, -7), ("bir hafta oldin", .day, -7)]
        for (phrase, unit, offset) in periods where clean.contains(phrase) {
            if interval == nil, let date = calendar.date(byAdding: unit, value: offset, to: now) { interval = calendar.dateInterval(of: unit, for: date) }
            clean = clean.replacingOccurrences(of: phrase, with: " ")
        }
        return Query(words: Array(tokens(clean).filter { !filler.contains($0) }.prefix(24)), interval: interval)
    }
    // Retain named services, category concepts and explicit modifiers in an AI rewrite.
    static func anchors(_ query: Query) -> [String] {
        query.words.filter { concept($0) != nil }
    }
    static func score(_ query: Query, fields: [String], modified: Date) -> Int? {
        if let interval = query.interval, !(modified >= interval.start && modified < interval.end) { return nil }
        guard !query.words.isEmpty else { return query.interval == nil ? nil : 1 }
        let words = fields.flatMap { tokens(String($0.prefix(20000)), limit: 4000) }
        var result = 0
        for q in query.words {
            if words.contains(q) { result += 10 }
            else if q.count >= 3 && words.contains(where: { $0.hasPrefix(q) || ($0.count >= 4 && q.hasPrefix($0)) }) { result += 6 }
            else if let group = concept(q), words.contains(where: { concept($0) == group }) { result += 3 }
            else { return nil } // no unrelated matches or fabricated answers
        }
        return result
    }
    static func capture(_ input: String) -> Capture? {
        let trimmed = String(input.prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = normalize(trimmed)
        // Never accept mnemonic/private key dictation. Only labels are allowed in this flow.
        if ["seed", "мнемони", "приватный ключ", "private key", "сид-фраз", "recovery phrase"].contains(where: { normalized.contains($0) }) { return nil }
        let groups = Set(tokens(trimmed).compactMap(concept))
        let kind: CaptureKind = groups.contains(1) ? .secret : (groups.contains(0) || groups.contains(9) ? .account : (!groups.isDisjoint(with: [2,3,4,5,10]) ? .document : .note))
        let category: String
        switch kind { case .account: category = "Account"; case .secret: category = "API key"; case .document: category = groups.contains(2) ? "Passport" : (groups.contains(3) ? "Agreement" : "Document"); case .note: category = "Note" }
        var title = trimmed
        for prefix in ["сохрани ", "добавь ", "save ", "add ", "saqla "] where normalize(title).hasPrefix(prefix) { title = String(title.dropFirst(prefix.count)); break }
        return Capture(kind: kind, title: title, category: category)
    }
}
