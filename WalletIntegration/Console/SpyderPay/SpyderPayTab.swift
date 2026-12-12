import Foundation

enum SpyderPayTab: String, CaseIterable, Identifiable {
    case home, transfer, payment, history, profile
    var id: String { rawValue }
    @MainActor init(page: SpyderPayModel.Page) {
        switch page {
        case .home, .card: self = .home
        case .transfer: self = .transfer
        case .payment: self = .payment
        case .history: self = .history
        case .profile: self = .profile
        }
    }
    @MainActor var page: SpyderPayModel.Page {
        switch self {
        case .home: return .home
        case .transfer: return .transfer
        case .payment: return .payment
        case .history: return .history
        case .profile: return .profile
        }
    }
    var title: String { title(in: .ru) }
    func title(in language: SpyderPayLanguage) -> String {
        switch self {
        case .home: return language.text("Главная", "Asosiy", "Home")
        case .transfer: return language.text("Переводы", "O‘tkazmalar", "Transfers")
        case .payment: return language.text("Оплата", "To‘lov", "Payments")
        case .history: return language.text("История", "Tarix", "History")
        case .profile: return language.text("Профиль", "Profil", "Profile")
        }
    }
    var symbol: String {
        switch self {
        case .home: return "house"
        case .transfer: return "arrow.left.arrow.right"
        case .payment: return "square.grid.2x2"
        case .history: return "clock"
        case .profile: return "person.crop.circle"
        }
    }
}
