import Foundation
import NaturalLanguage

/// Neural similarity from Apple's local sentence embeddings when installed/supported.
/// No index on disk; no password, secret-note body, attachment bytes or OCR is passed to this model.
enum PassNeuralSearch {
    static func results(_ records: [SpyderIDRecord], query: String) -> [SpyderIDRecord] {
        let exact = PassSearch.results(records, query: query)
        let parsed = PassLanguage.query(query)
        guard !parsed.words.isEmpty else { return exact }
        let input = parsed.words.joined(separator: " ")
        let recognizer = NLLanguageRecognizer(); recognizer.processString(input)
        guard let language = recognizer.dominantLanguage, let embedding = NLEmbedding.sentenceEmbedding(for: language), embedding.vector(for: input) != nil else { return exact }
        let existing = Set(exact.map(\.id))
        let ranked = records.prefix(200).compactMap { item -> (SpyderIDRecord, Double)? in
            guard !existing.contains(item.id) else { return nil }
            if let interval = parsed.interval, !interval.contains(item.modified) { return nil }
            let fields = [item.title, item.categoryLabel ?? "", item.searchDescription ?? ""].joined(separator: " ")
            guard embedding.vector(for: fields) != nil else { return nil }
            let distance = embedding.distance(between: input, and: fields, distanceType: .cosine)
            guard distance.isFinite, distance >= 0, distance < 0.45 else { return nil }
            return (item, distance)
        }.sorted { $0.1 < $1.1 }.prefix(8).map(\.0)
        return exact + ranked
    }
}
