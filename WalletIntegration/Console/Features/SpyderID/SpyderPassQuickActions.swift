import SwiftUI
import Combine

// Only a route enum crosses the system boundary. No secret parameters/results or donation.
enum PassQuickMode: String { case capture, search, library }
@MainActor final class PassQuickRouter: ObservableObject {
    static let shared = PassQuickRouter()
    struct Request: Equatable { let id = UUID(); let mode: PassQuickMode; let date = Date() }
    @Published private(set) var request: Request?
    func open(_ mode: PassQuickMode) { request = Request(mode: mode) }
    func take() -> Request? {
        defer { request = nil }
        guard let request, abs(Date().timeIntervalSince(request.date)) < 120 else { return nil }
        return request
    }
}
