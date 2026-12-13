import Foundation

enum RootMessengerService: String, Codable, CaseIterable, Identifiable {
    case names, ingress, relay, mailbox, push
    var id: String { rawValue }
    var title: String {
        switch self {
        case .names: return "Identity Network"
        case .ingress: return "HTTPS · Directory"
        case .relay: return "Relay"
        case .mailbox: return "Mailbox"
        case .push: return "Push Gateway"
        }
    }
    var subtitle: String {
        switch self {
        case .names: return "4 валидатора и Identity Gateway"
        case .ingress: return "Публичный HTTPS и каталог устройств"
        case .relay: return "Передача зашифрованных пакетов"
        case .mailbox: return "Недоставленные сообщения"
        case .push: return "Уведомления APNs"
        }
    }
    var icon: String {
        switch self {
        case .names: return "network"
        case .ingress: return "lock.shield"
        case .relay: return "antenna.radiowaves.left.and.right"
        case .mailbox: return "tray.full"
        case .push: return "bell"
        }
    }
}
enum RootMessengerAction: String, Codable, Identifiable {
    case start, stop, restart
    var id: String { rawValue }
    var title: String {
        switch self { case .start: return "Запустить"; case .stop: return "Остановить"; case .restart: return "Перезапустить" }
    }
}
struct RootMessengerCommand: Encodable { let service: RootMessengerService; let action: RootMessengerAction }
struct RootMessengerConfig: Decodable { let json: String }
struct RootMessengerStatus: Decodable {
    struct Job: Decodable, Identifiable {
        let id: RootMessengerService
        let state: String
        let pid: Int?
        let exit_code: Int?
        let runs: Int?
        let cpu_pct: Double?
        let rss_bytes: UInt64?
        var label: String {
            switch state {
            case "running": return "Процесс запущен"
            case "loaded": return "Ожидание запуска / перезапуска"
            case "stopped": return "Остановлен"
            case "unconfigured": return "Не установлен на Mac"
            case "unsupported": return "Требуется macOS"
            default: return "Состояние не подтверждено"
            }
        }
        var actions: [RootMessengerAction] {
            switch state {
            case "stopped": return [.start]
            case "running", "loaded": return [.stop, .restart]
            default: return []
            }
        }
    }
    struct Validator: Decodable, Identifiable {
        let id: Int; let state: String; let height: UInt64?
    }
    struct Manifest: Decodable {
        struct Member: Decodable, Equatable { let public_key: String; let power: UInt64 }
        let chain_id: String; let genesis_hash: String; let validator_set_hash: String; let members: [Member]
    }
    struct Event: Decodable, Identifiable { let id: Int; let at: Int; let action: String; let result: String }
    let version: Int; let observed_at: Int; let jobs: [Job]; let validators: [Validator]; let manifest: Manifest?
    let export_available: Bool; let load_average: [Double]?; let events: [Event]
    var isValid: Bool {
        version == 1 && jobs.count == RootMessengerService.allCases.count && Set(jobs.map(\.id)) == Set(RootMessengerService.allCases) &&
        (manifest == nil ? validators.isEmpty : validators.count == 4 && Set(validators.map(\.id)) == Set(0..<4) && manifest?.chain_id == "spider-names-devnet-1") &&
        observed_at > 0
    }
    var responding: Int { validators.filter { $0.state == "responding" && $0.height != nil }.count }
}
