import Foundation
import UIKit

/// All transient decrypted movie/audio files are isolated under one protected directory.
/// Clean stale files on cold process launch, including after a previous crash.
enum PassTemporaryMedia {
    private static var root: URL { FileManager.default.temporaryDirectory.appendingPathComponent("SpyderPassTransientMedia", isDirectory: true) }
    static func cleanStale() { try? FileManager.default.removeItem(at: root) }
    static func directory() throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        // Reapply protection on an existing root, not only on first creation.
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: root.path)
        var dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.protectionKey: FileProtectionType.complete])
        do { var flags = URLResourceValues(); flags.isExcludedFromBackup = true; try dir.setResourceValues(flags); return dir }
        catch { try? fm.removeItem(at: dir); throw error }
    }
}
