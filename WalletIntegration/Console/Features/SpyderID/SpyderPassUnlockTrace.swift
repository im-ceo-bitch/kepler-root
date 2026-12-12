import OSLog

/// Fixed stage markers only. No account IDs, secrets, metadata, record counts,
/// device identifiers or errors from cryptographic storage are logged.
enum SpyderPassUnlockTrace {
    private static let logger = Logger(subsystem: "com.spyder.wallet", category: "PassUnlock")
    static func mark(_ stage: String) {
        logger.notice("Pass unlock: \(stage, privacy: .public)")
    }
}
