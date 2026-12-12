import Foundation

/// Slots do not create users or grant permissions. Only a server-accepted OAuth
/// identity may bind a slot, and a single identity cannot occupy multiple slots.
enum SpyderPayTestSlot: String, CaseIterable, Identifiable {
    case a, b, merchant
    var id: String { rawValue }
    var label: String { self == .merchant ? "Business" : rawValue.uppercased() }
    func accepts(role: String) -> Bool { self == .merchant ? role == "merchant" : role == "customer" }
}

struct SpyderPayTestSlots {
    private(set) var bindings: [SpyderPayTestSlot: String] = [:]
    func accepts(_ fingerprint: String, for slot: SpyderPayTestSlot) -> Bool {
        guard !fingerprint.isEmpty else { return false }
        if let current = bindings[slot], current != fingerprint { return false }
        return !bindings.contains { $0.key != slot && $0.value == fingerprint }
    }
    mutating func bind(_ fingerprint: String, to slot: SpyderPayTestSlot) -> Bool {
        guard accepts(fingerprint, for: slot) else { return false }
        bindings[slot] = fingerprint
        return true
    }
}

enum SpyderPayHealthState: Equatable {
    case unchecked, checking, compatible, unavailable, incompatible
}

enum SpyderPayLanguage: String, CaseIterable, Identifiable {
    case ru, uz, en
    var id: String { rawValue }
    var title: String {
        switch self { case .ru: return "Русский"; case .uz: return "O‘zbekcha"; case .en: return "English" }
    }
    var locale: Locale { Locale(identifier: rawValue == "uz" ? "uz_Latn_UZ" : rawValue) }
    func text(_ ru: String, _ uz: String, _ en: String) -> String {
        switch self { case .ru: return ru; case .uz: return uz; case .en: return en }
    }
}
