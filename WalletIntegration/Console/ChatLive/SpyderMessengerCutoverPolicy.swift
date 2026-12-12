import Foundation

/// Native-only cutover. The legacy transport is retired for every build.
/// A build without the linked native provider stays unavailable, never falls
/// back to Cloudflare. The compile flag controls linkage, not transport policy.
enum SpyderMessengerCutoverPolicy {
    static var candidate: Bool { true }
    static var nativeLinked: Bool {
#if SPYDER_MESSENGER_V2
        true
#else
        false
#endif
    }
    enum Failure: LocalizedError {
        case unavailable, nativeNotLinked, legacyDisabled, invalidName, contextChanged, unsupported
        var errorDescription: String? {
            switch self {
            case .unavailable: "Новый движок сообщений пока недоступен."
            case .nativeNotLinked: "В этой сборке не подключена нативная библиотека Spyder Messenger."
            case .legacyDisabled: "Старый сервис сообщений отключён в этой сборке."
            case .invalidName: "Недопустимое имя .spyder."
            case .contextChanged: "Активный профиль изменился."
            case .unsupported: "Эта функция ещё не подключена к новому движку."
            }
        }
    }
    static func requireLegacy() throws {
        throw Failure.legacyDisabled
    }
    static func name(_ input: String, prefix: Bool) throws -> String {
        guard input.utf8.count <= 64, input.utf8.allSatisfy({ $0 < 128 }) else { throw Failure.invalidName }
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasSuffix(".spyder") { value.removeLast(7) }
        let bytes = value.utf8
        guard (prefix ? 2 : 3) <= bytes.count, bytes.count <= 32,
              !value.hasPrefix("-"), (prefix || !value.hasSuffix("-")),
              bytes.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { throw Failure.invalidName }
        // Consensus additionally rejects reserved names; final authority is SNS.
        if !prefix && (value.hasPrefix("xn--") || ["admin","api","root","wallet","support","spyder","spider","system","security","official","messenger","vault","network","status","www","dns","postmaster"].contains(value)) { throw Failure.invalidName }
        return value
    }
    static func sameContext(epoch: Int, current: Int, owner: String?, active: String?, unlocked: Bool) -> Bool {
        epoch == current && owner != nil && owner == active && unlocked
    }
}
