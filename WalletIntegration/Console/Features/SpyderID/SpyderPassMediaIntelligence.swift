import Foundation
import Vision
import ImageIO
import AVFoundation
import PDFKit
import UniformTypeIdentifiers
import UIKit

/// Actual local Vision models: OCR and image classification. Bounded work and no network.
enum PassMediaIntelligence {
    typealias Evidence = PassMediaBatch.Evidence
    static func inspect(data: Data, name: String, locale: String) async throws -> Evidence {
        guard !data.isEmpty, data.count <= 10 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
        let worker = Task.detached(priority: .userInitiated) { () throws -> Evidence in
            try Task.checkCancellation()
            if let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
               let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary) {
                let result = try scan(image, locale: locale)
                let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
                let ext = type?.preferredFilenameExtension ?? "image"
                return Evidence(kind: "Media", text: result.0, labels: result.1, name: safeName(name, ext: ext), partial: CGImageSourceGetCount(source) > 1 || result.0.count >= 20000 || result.2.count >= 12, codes: result.2)
            }
            if let pdf = PDFDocument(data: data) {
                guard !pdf.isLocked, pdf.pageCount > 0 else { return Evidence(kind: "Document", text: "", name: "Original.pdf", partial: true) }
                var texts: [String] = [], codes: [String] = [], total = 0
                var partial = pdf.pageCount > 10
                for index in 0..<min(pdf.pageCount, 10) {
                    try Task.checkCancellation()
                    guard let page = pdf.page(at: index) else { partial = true; continue }
                    let result = try autoreleasepool { () -> (String, [String]) in
                        let embedded = page.string ?? ""
                        if !embedded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (embedded, []) }
                        let image = page.thumbnail(of: CGSize(width: 1600, height: 1600), for: .mediaBox)
                        guard let cg = image.cgImage else { return ("", []) }
                        let recognized = try scan(cg, locale: locale)
                        return (recognized.0, recognized.2)
                    }
                    let remaining = max(0, 20000 - total)
                    let clipped = String(result.0.prefix(remaining))
                    texts.append(clipped); total += clipped.count
                    codes.append(contentsOf: result.1.prefix(max(0, 12 - codes.count)))
                    if result.0.isEmpty { partial = true }
                    if result.0.count > remaining || total >= 20000 { partial = true; break }
                }
                return Evidence(kind: "Document", text: String(texts.joined(separator: "\u{000C}").prefix(20000)), name: "Original.pdf", partial: partial, codes: codes)
            }
            let suffix = (name as NSString).pathExtension.lowercased()
            if ["txt", "csv", "tsv", "md", "json", "log"].contains(suffix) {
                let decoded = String(data: data, encoding: .utf8) ?? (data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) ? String(data: data, encoding: .utf16) : nil)
                guard let decoded else { return Evidence(kind: "Document", text: "", name: "Original." + suffix, partial: true) }
                return Evidence(kind: "Document", text: String(decoded.prefix(20000)), name: "Original." + suffix, partial: decoded.count > 20000)
            }
            // AVFoundation needs a URL for a movie. A short-lived, Data Protection Complete
            // file is excluded from backup and removed on every exit. No plaintext durable cache.
            guard let type = UTType(filenameExtension: suffix), type.conforms(to: .movie) else { return Evidence(kind: "Document", text: "", name: PassMediaBatch.safeOriginalName(name), partial: true) }
            let directory = try PassTemporaryMedia.directory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("Original").appendingPathExtension(type.preferredFilenameExtension ?? "mov")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            let asset = AVURLAsset(url: url)
            let loadedDuration = try await asset.load(.duration)
            let duration = loadedDuration.seconds
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard duration.isFinite, duration > 0, !videoTracks.isEmpty else { throw SpyderIDFailure.invalidRecord }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true; generator.maximumSize = CGSize(width: 1600, height: 1600)
            var texts: [String] = []; var labels: Set<String> = []; var codes: [String] = []
            for fraction in [0.05, 0.25, 0.5, 0.75, 0.95] {
                try Task.checkCancellation()
                if let frame = try? generator.copyCGImage(at: CMTime(seconds: duration * fraction, preferredTimescale: 600), actualTime: nil), let result = try? scan(frame, locale: locale) {
                    if !result.0.isEmpty, !texts.contains(result.0) { texts.append(result.0) }; labels.formUnion(result.1); codes.append(contentsOf: result.2.prefix(max(0, 12 - codes.count)))
                }
            }
            if let spoken = await PassVideoSpeech.transcribe(asset: asset, duration: duration, locale: locale, directory: directory), !spoken.isEmpty { texts.append(spoken) }
            try Task.checkCancellation()
            return Evidence(kind: "Video", text: String(texts.joined(separator: "\n").prefix(20000)), labels: Array(labels.sorted().prefix(8)), name: safeName(name, ext: type.preferredFilenameExtension ?? "mov"), partial: true, codes: codes)
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
    private static func safeName(_ name: String, ext: String) -> String {
        // Do not include untrusted attachment names in searchable metadata.
        "Original." + ext
    }
    private static func scan(_ image: CGImage, locale: String) throws -> (String, [String], [String]) {
        let ocr = VNRecognizeTextRequest(); ocr.recognitionLevel = .accurate; ocr.usesLanguageCorrection = false
        if let supported = try? ocr.supportedRecognitionLanguages() {
            let chosen = [locale, "en-US", "ru-RU"].filter { supported.contains($0) }
            if !chosen.isEmpty { ocr.recognitionLanguages = chosen.enumerated().filter { index, value in !chosen.prefix(index).contains(value) }.map { $0.element } }
        }
        let vision = VNClassifyImageRequest()
        let barcode = VNDetectBarcodesRequest(); barcode.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([ocr]); try Task.checkCancellation()
        // Classification may not be available for every device/revision; OCR remains useful.
        try? handler.perform([vision]); try Task.checkCancellation()
        try? handler.perform([barcode]); try Task.checkCancellation()
        let text = (ocr.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        let labels = (vision.results ?? []).filter { $0.confidence >= 0.35 }.prefix(5).map(\.identifier)
        let codes = (barcode.results ?? []).compactMap(\.payloadStringValue).filter { $0.utf8.count <= 16384 }
        return (String(text.prefix(20000)), labels, Array(codes.prefix(12)))
    }
}
