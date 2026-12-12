import SwiftUI
import UIKit
import PhotosUI
import VisionKit
import UniformTypeIdentifiers
import CoreTransferable

// Load the selected original through a bounded file representation, never the whole photo library.
struct PassPhotoImport: Transferable {
    let data: Data
    let name: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let url = received.file
            let limit = 10 * 1024 * 1024
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= limit else { throw SpyderIDFailure.tooLarge }
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            let data = try handle.read(upToCount: limit + 1) ?? Data()
            guard !data.isEmpty, data.count <= limit else { throw SpyderIDFailure.tooLarge }
            return PassPhotoImport(data: data, name: url.lastPathComponent)
        }
    }
}

/// System document scanner. Produces an in-memory PDF, with a bounded page size and count.
struct PassDocumentScanner: UIViewControllerRepresentable {
    let completion: (Result<Data, Error>?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController(); controller.delegate = context.coordinator; return controller
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: VNDocumentCameraViewController, coordinator: Coordinator) { controller.delegate = nil }
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let completion: (Result<Data, Error>?) -> Void
        private var completed = false
        init(completion: @escaping (Result<Data, Error>?) -> Void) { self.completion = completion }
        private func finish(_ result: Result<Data, Error>?) { guard !completed else { return }; completed = true; completion(result) }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { finish(nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { finish(.failure(error)) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            guard (1...10).contains(scan.pageCount) else { finish(.failure(SpyderIDFailure.tooLarge)); return }
            let page = CGRect(x: 0, y: 0, width: 595, height: 842)
            let renderer = UIGraphicsPDFRenderer(bounds: page)
            var renderedPages = 0
            let data = renderer.pdfData { context in
                for index in 0..<scan.pageCount {
                    autoreleasepool {
                        let original = scan.imageOfPage(at: index)
                        guard original.size.width > 0, original.size.height > 0 else { return }
                        let scale = min(1, 1500 / max(original.size.width, original.size.height))
                        let size = CGSize(width: max(1, original.size.width * scale), height: max(1, original.size.height * scale))
                        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
                        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in original.draw(in: CGRect(origin: .zero, size: size)) }
                        let image = resized.jpegData(compressionQuality: 0.76).flatMap { UIImage(data: $0) } ?? resized
                        context.beginPage(); renderedPages += 1
                        let fit = min((page.width - 24) / size.width, (page.height - 24) / size.height)
                        let w = size.width * fit, h = size.height * fit
                        image.draw(in: CGRect(x: (page.width-w)/2, y: (page.height-h)/2, width: w, height: h))
                    }
                }
            }
            guard renderedPages == scan.pageCount, !data.isEmpty, data.count <= 10 * 1024 * 1024 else { finish(.failure(SpyderIDFailure.tooLarge)); return }
            finish(.success(data))
        }
    }
}
