import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Only fixed public URLs from PassBrand.catalog. No cookies, credentials, redirects or arbitrary model URLs.
private final class PassLogoRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
enum PassLogoFetch {
    static func download(_ id: String) async throws -> Data {
        guard let brand = PassBrand.registered(id), let url = URL(string: brand.iconURL) else { throw URLError(.badURL) }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.urlCache = nil; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 8; config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: PassLogoRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url); request.setValue("image/png,image/x-icon,image/vnd.microsoft.icon,image/jpeg,image/webp", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
              http.expectedContentLength <= Int64(PassBrand.maxDownload) else { throw URLError(.badServerResponse) }
        var data = Data(); data.reserveCapacity(16 * 1024)
        for try await byte in bytes {
            guard data.count < PassBrand.maxDownload else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        // Decode only raster image data and re-encode a bounded thumbnail. No SVG, HTML, scripts, or EXIF persisted.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let sourceType = CGImageSourceGetType(source),
              ["public.png", "public.jpeg", "com.microsoft.ico", "org.webmproject.webp", "com.compuserve.gif"].contains(sourceType as String),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = props[kCGImagePropertyPixelWidth as String] as? Int, let height = props[kCGImagePropertyPixelHeight as String] as? Int,
              (1...1024).contains(width), (1...1024).contains(height),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways as String: true, kCGImageSourceThumbnailMaxPixelSize as String: 96, kCGImageSourceCreateThumbnailWithTransform as String: true] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { throw URLError(.cannotDecodeContentData) }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination), output.length <= PassBrand.maxStoredIcon else { throw URLError(.cannotDecodeContentData) }
        return output as Data
    }
}
