import Foundation
import CryptoKit

/// Append-only backup directory. Immutable objects are reused, manifests are committed last.
enum PassDrive {
    struct Manifest: Codable { let version: Int; let created: Date; let objects: [String] }
    struct Receipt { let written: Int; let reused: Int; let manifest: String }
    static func validTag(_ value: String) -> Bool { value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    static func regular(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw SpyderIDFailure.storage }
    }
    static func directory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw SpyderIDFailure.storage }
    }
    static func write(_ records: [SpyderIDRecord], root: URL, key: SymmetricKey) throws -> Receipt {
        try directory(root)
        let folder = root.appendingPathComponent("SpyderPass", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try directory(folder)
        // Existing manifests must be readable with this key; never silently switch keys.
        let old = try manifests(folder)
        if let previous = old.first { _ = try readManifest(previous, key: key) }
        var names: [String] = []; var written = 0; var reused = 0
        for record in records {
            try Task.checkCancellation()
            try SpyderIDRepository.validate(record)
            let tag = try PassPortable.tag(PassPortable.encode(record), key: key, domain: "drive-object")
            let name = tag + ".spobj"; let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                try regular(url)
                let found = try PassPortable.open(SpyderIDRecord.self, PassPortable.readFile(url), key: key, domain: "drive-object")
                guard found == record else { throw SpyderIDFailure.storage }
                reused += 1
            } else {
                let bytes = try PassPortable.seal(record, key: key, domain: "drive-object")
                try bytes.write(to: url, options: [.atomic])
                guard try PassPortable.readFile(url) == bytes else { throw SpyderIDFailure.storage }
                written += 1
            }
            names.append(tag)
        }
        try Task.checkCancellation()
        let manifest = Manifest(version: 1, created: Date(), objects: names)
        let name = String(format: "%020.0f", Date().timeIntervalSince1970 * 1000) + "-" + UUID().uuidString + ".spmanifest"
        let url = folder.appendingPathComponent(name)
        let bytes = try PassPortable.seal(manifest, key: key, domain: "drive-manifest")
        // Unique name; prior manifests remain available on interruption or deletion.
        try bytes.write(to: url, options: [.atomic])
        guard try readManifest(url, key: key) == records else { throw SpyderIDFailure.storage }
        return Receipt(written: written, reused: reused, manifest: name)
    }
    static func manifests(_ folder: URL) throws -> [URL] {
        try directory(folder)
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "spmanifest" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    static func readManifest(_ url: URL, key: SymmetricKey) throws -> [SpyderIDRecord] {
        try regular(url)
        let manifest = try PassPortable.open(Manifest.self, PassPortable.readFile(url), key: key, domain: "drive-manifest")
        guard manifest.version == 1, manifest.objects.count <= 100_000, Set(manifest.objects).count == manifest.objects.count else { throw SpyderIDFailure.invalidRecord }
        var records: [SpyderIDRecord] = []; var total = 0
        for tag in manifest.objects {
            try Task.checkCancellation()
            guard validTag(tag) else { throw SpyderIDFailure.invalidRecord }
            let object = url.deletingLastPathComponent().appendingPathComponent(tag + ".spobj")
            try regular(object)
            let bytes = try PassPortable.readFile(object)
            total += bytes.count; guard total <= PassPortable.limit else { throw SpyderIDFailure.tooLarge }
            let record = try PassPortable.open(SpyderIDRecord.self, bytes, key: key, domain: "drive-object")
            guard try PassPortable.tag(PassPortable.encode(record), key: key, domain: "drive-object") == tag else { throw SpyderIDFailure.storage }
            try SpyderIDRepository.validate(record); records.append(record)
        }
        guard Set(records.map(\.id)).count == records.count else { throw SpyderIDFailure.invalidRecord }
        return records
    }
}
