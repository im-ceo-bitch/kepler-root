import Foundation
import Vision
import PDFKit
import UIKit

// Bounded, entirely on-device OCR. No temp image files. Scanned pages are processed one at a time.
enum SIDAssistant {
    static func extract(_ data: Data) async throws -> String {
        guard data.count <= 10 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
        let worker = Task.detached(priority: .userInitiated) { () throws -> String in
            if let document = PDFDocument(data: data) {
                var text = ""
                for i in 0..<min(document.pageCount, 10) {
                    try Task.checkCancellation()
                    guard let page = document.page(at: i) else { continue }
                    var result = page.string ?? ""
                    if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        result = try autoreleasepool {
                            let image = page.thumbnail(of: CGSize(width: 1600, height: 1600), for: .mediaBox)
                            guard let cg = image.cgImage else { return "" }
                            return try recognize(VNImageRequestHandler(cgImage: cg))
                        }
                    }
                    text += "\n" + result
                    if text.count >= 20000 { break }
                }
                return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20000))
            }
            try Task.checkCancellation()
            return try recognize(VNImageRequestHandler(data: data))
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
    private static func recognize(_ handler: VNImageRequestHandler) throws -> String {
        let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try handler.perform([request]); try Task.checkCancellation()
        return String((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n").prefix(20000))
    }
}
