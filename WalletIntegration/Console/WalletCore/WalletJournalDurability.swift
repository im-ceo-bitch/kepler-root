import Foundation

/// Public transaction metadata only. A persistent sentinel distinguishes a new
/// journal from a missing initialized journal. Not a cross-device backup.
enum WalletJournalDurability {
    enum Failure: LocalizedError {
        case lost, invalidMarker
        var errorDescription: String? { "Журнал транзакций недоступен или повреждён. Не повторяйте перевод." }
    }
    private static let markerBytes = Data("spyder-wallet-journal-v1\n".utf8)
    private static func marker(_ file: URL) -> URL { file.appendingPathExtension("initialized") }
    private static func initialized(_ file: URL) throws -> Bool {
        do {
            let data = try Data(contentsOf: marker(file))
            guard data == markerBytes else { throw Failure.invalidMarker }
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return false }
    }
    static func read(_ file: URL) throws -> Data? {
        let known = try initialized(file)
        do { return try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            guard !known else { throw Failure.lost }
            return nil
        }
    }
    private static func atomicWrite(_ data: Data, to file: URL) throws {
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.synchronize()
    }
    /// Adopt a validated legacy journal on read. Never adopt corrupted bytes.
    static func adoptValidated(_ file: URL) throws {
        guard try !initialized(file) else { return }
        guard FileManager.default.fileExists(atPath: file.path) else { throw Failure.lost }
        try atomicWrite(markerBytes, to: marker(file))
    }
    static func write(_ data: Data, to file: URL) throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        #endif
        // A crash between writes must fail closed, not guess whether funds moved.
        if try initialized(file) {
            guard FileManager.default.fileExists(atPath: file.path) else { throw Failure.lost }
        } else {
            try atomicWrite(markerBytes, to: marker(file))
        }
        try atomicWrite(data, to: file)
    }
}
