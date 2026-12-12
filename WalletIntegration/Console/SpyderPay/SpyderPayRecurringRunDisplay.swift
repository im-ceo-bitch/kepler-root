import Foundation
import SpyderPayKit

/// Keep Foundation formatting outside SwiftUI result-builder expressions.
enum SpyderPayRecurringRunDisplay {
    static func summary(_ run: SandboxRecurringRun, hidden: Bool) -> String {
        let dueDate = Date(timeIntervalSince1970: TimeInterval(run.due))
        let due: String = dueDate.formatted(date: .abbreviated, time: .shortened)
        let amount: String = hidden ? "•••• UZS" : "\(run.amount.formatted()) UZS"
        let attempt: String = "попытка \(run.attempt)"
        let parts: [String] = [due, amount, run.state, attempt]
        return parts.joined(separator: " · ")
    }
}
