import Foundation

/// Local-only bounded ingestion. Neither OCR text, QR payloads nor original bytes are cloud inputs.
enum PassMediaBatch {
    static let maxCount = 6
    static let maxItemBytes = 10 * 1024 * 1024
    static let maxTotalBytes = 15 * 1024 * 1024
    static let maxExtractedPerFile = 6
    static let maxCaptionCharacters = 16_384

    struct Evidence: Sendable {
        let kind: String
        let text: String
        let labels: [String]
        let name: String
        let partial: Bool
        let codes: [String]
        init(kind: String, text: String, labels: [String] = [], name: String, partial: Bool, codes: [String] = []) {
            self.kind = kind; self.text = text; self.labels = labels; self.name = name; self.partial = partial; self.codes = codes
        }
    }
    struct Draft: Identifiable {
        var record: SpyderIDRecord
        let sourceIndex: Int
        let extracted: Bool
        var selected = true
        var id: UUID { record.id }
        var valid: Bool {
            !selected || !extracted || (record.kind == .passwords
                ? !PassChatCapture.trim(record.username).isEmpty && record.username.count <= 4096 && !record.password.isEmpty && record.password.count <= 16384
                : !PassChatCapture.trim(record.note).isEmpty && record.note.count <= 200000)
        }
    }
    struct Result {
        let drafts: [Draft]
        let partial: Bool
    }
    static func permits(_ sizes: [Int], caption: String) -> Bool {
        guard (1...maxCount).contains(sizes.count), caption.count <= maxCaptionCharacters else { return false }
        var total = 0
        for size in sizes {
            guard size > 0, size <= maxItemBytes, size <= maxTotalBytes - total else { return false }
            total += size
        }
        return true
    }

    // Split only on explicit service headings or blank lines between complete blocks.
    // Never pair a password from one block with a username from another.
    static func sections(_ text: String) -> [String] {
        if text.contains("\u{000C}") { return text.components(separatedBy: "\u{000C}").flatMap { sections($0) } }
        var blocks: [String] = [], lines: [String] = []
        var complete = false, awaitingValue = false
        func flush() { if !lines.isEmpty { blocks.append(lines.joined(separator: "\n")); lines = [] }; complete = false; awaitingValue = false }
        let label = #"(?:password|пароль|parol|api[ -]?(?:key|ключ|token)|token|токен)"#
        for line in text.components(separatedBy: .newlines) {
            let normalized = PassLanguage.normalize(PassChatCapture.trim(line)).trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            let heading = PassChatCapture.services.contains { service in
                normalized == PassLanguage.normalize(service.title) || normalized == service.host || service.words.contains(normalized)
            }
            if heading && !lines.isEmpty { flush() }
            if normalized.isEmpty { if complete { flush() }; continue }
            if awaitingValue { complete = true; awaitingValue = false }
            if line.range(of: "(?i)^\\s*" + label + "\\s*[:=]\\s*\\S+", options: .regularExpression) != nil { complete = true }
            if line.range(of: "(?i)^\\s*" + label + "\\s*$", options: .regularExpression) != nil { awaitingValue = true }
            lines.append(line)
        }
        flush()
        return blocks
    }
    static func safeOriginalName(_ input: String) -> String {
        let ext = (input as NSString).pathExtension.lowercased()
        let allowed: Set<String> = ["pdf", "txt", "csv", "tsv", "md", "json", "log", "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "bmp", "mov", "mp4", "m4v", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf", "zip", "m4a", "mp3", "wav"]
        return "Original." + (allowed.contains(ext) ? ext : "bin")
    }
    static func build(data: Data, evidence: Evidence, caption: String, sourceIndex: Int) -> Result {
        let combined = caption + "\n" + evidence.text
        let restricted = PassIntelligencePolicy.restricted(combined)
        let blocks = sections(evidence.text)
        var extracted: [SpyderIDRecord] = []
        var incomplete = evidence.partial
        if !restricted && evidence.kind != "Video" {
            for block in blocks {
                let countBefore = extracted.count
                // A caption can supply a service only for a single unambiguous block.
                let hint = blocks.count == 1 ? caption : ""
                if let c = PassIntelligencePolicy.credential(caption: hint, evidence: block) {
                    var record = SpyderIDRecord(kind: .passwords)
                    record.title = c.service; record.website = c.host; record.username = c.username; record.password = c.secret
                    if record.username.isEmpty {
                        let names = PassIntelligencePolicy.matches(#"(?im)^\s*(?:username|login|логин|foydalanuvchi)\s*[:=]\s*[^\r\n]+"#, in: block)
                        if names.count == 1, let separator = names[0].firstIndex(where: { $0 == ":" || $0 == "=" }) {
                            record.username = PassChatCapture.trim(String(names[0][names[0].index(after: separator)...]))
                        }
                    }
                    record.categoryLabel = "Account"; record.searchDescription = PassIntelligencePolicy.projectHint(caption)
                    extracted.append(record)
                }
                if let k = PassIntelligencePolicy.key(caption: hint, evidence: block) {
                    var record = SpyderIDRecord(kind: .notes); record.title = k.title; record.note = k.value
                    record.privateNote = true; record.categoryLabel = "API key"; record.searchDescription = PassIntelligencePolicy.projectHint(caption)
                    extracted.append(record)
                }
                if PassIntelligencePolicy.containsSecretHint(block) && extracted.count == countBefore { incomplete = true }
                if extracted.count > maxExtractedPerFile { incomplete = true; break }
            }
        }
        // QR values are untrusted payloads; never open URLs, run commands or infer credentials.
        var seen = Set<String>()
        for code in evidence.codes where !code.isEmpty && code.utf8.count <= 16384 && seen.insert(code).inserted {
            guard extracted.count < maxExtractedPerFile else { incomplete = true; break }
            var record = SpyderIDRecord(kind: .notes); record.title = "QR code"; record.note = code
            record.privateNote = true; record.categoryLabel = "Protected QR"; record.searchDescription = PassIntelligencePolicy.projectHint(caption)
            extracted.append(record)
        }
        if PassIntelligencePolicy.containsSecretHint(evidence.text) && extracted.isEmpty { incomplete = true }
        if extracted.count > maxExtractedPerFile { incomplete = true }
        var source = SpyderIDRecord(kind: .documents)
        let category = PassIntelligencePolicy.category(caption: caption, evidence: evidence.text, media: evidence.kind)
        source.categoryLabel = restricted ? "Protected media" : category
        source.title = source.categoryLabel ?? "Document"
        source.fileName = safeOriginalName(evidence.name); source.fileData = data
        source.privateNote = true; source.note = caption
        let services = Set(extracted.compactMap { item in PassChatCapture.services.first { $0.host == item.website || item.title == $0.title + " API key" }?.title })
        let metadata = [PassIntelligencePolicy.projectHint(caption)].compactMap { $0 } + services.sorted()
        source.searchDescription = metadata.isEmpty ? nil : metadata.joined(separator: ", ")
        // Retain OCR privately for explicit local viewing, not public/search metadata.
        if !restricted && !PassIntelligencePolicy.containsSecretHint(combined) && extracted.isEmpty && evidence.codes.isEmpty && !evidence.text.isEmpty {
            source.recognizedText = String(evidence.text.prefix(20000))
        }
        return Result(drafts: [Draft(record: source, sourceIndex: sourceIndex, extracted: false)] + extracted.prefix(maxExtractedPerFile).map { Draft(record: $0, sourceIndex: sourceIndex, extracted: true) }, partial: incomplete)
    }

    /// Called inside the repository transaction. Existing records are never overwritten.
    /// Identical source bytes + caption, credentials and private notes are reused on retry.
    static func merge(_ incoming: [SpyderIDRecord], into current: inout [SpyderIDRecord]) throws -> [UUID] {
        var ids: [UUID] = []
        for var item in incoming {
            if let old = current.first(where: { equivalent($0, item) }) { if !ids.contains(old.id) { ids.append(old.id) }; continue }
            guard !current.contains(where: { $0.id == item.id }) else { throw SpyderIDFailure.conflict }
            item.modified = Date(); current.append(item); ids.append(item.id)
        }
        return ids
    }
    private static func equivalent(_ a: SpyderIDRecord, _ b: SpyderIDRecord) -> Bool {
        guard a.kind == b.kind, a.passkey == nil, b.passkey == nil else { return false }
        switch a.kind {
        case .documents:
            return a.fileData != nil && a.fileData == b.fileData && a.note == b.note && a.categoryLabel == b.categoryLabel
        case .passwords:
            return a.website == b.website && a.username == b.username && a.password == b.password && a.searchDescription == b.searchDescription
        case .notes:
            return a.note == b.note && a.categoryLabel == b.categoryLabel && a.title == b.title && a.searchDescription == b.searchDescription
        }
    }
}
