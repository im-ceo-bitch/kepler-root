import Foundation

/// No last-writer-wins. No automatic resurrection of a missing remote snapshot.
enum PassSyncDecision: Equatable { case upload, download, equal, conflict }
enum PassSyncPolicy {
    static func decide(local: String, remote: String?, baseline: String?, localEmpty: Bool) -> PassSyncDecision {
        guard let remote else { return baseline == nil ? .upload : .conflict }
        if local == remote { return .equal }
        guard let baseline else { return localEmpty ? .download : .conflict }
        if remote == baseline { return .upload }
        if local == baseline { return .download }
        return .conflict
    }
}
