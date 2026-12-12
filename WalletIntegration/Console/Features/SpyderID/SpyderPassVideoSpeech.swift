import Foundation
import AVFoundation
import Speech

/// Local speech over the first 30 seconds of a selected movie. No remote fallback.
/// The caller owns a Data Protection Complete directory and deletes it in defer.
enum PassVideoSpeech {
    static func transcribe(asset: AVAsset, duration: Double, locale: String, directory: URL) async -> String? {
        guard !Task.isCancelled, let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { return nil }
        guard let speech = SFSpeechRecognizer(locale: Locale(identifier: locale)), speech.supportsOnDeviceRecognition else { return nil }
        let authorized: Bool
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            authorized = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        } else { authorized = SFSpeechRecognizer.authorizationStatus() == .authorized }
        guard authorized, speech.isAvailable, !Task.isCancelled else { return nil }
        let url = directory.appendingPathComponent("Audio.m4a")
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        exporter.outputURL = url; exporter.outputFileType = .m4a
        exporter.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: min(duration, 30), preferredTimescale: 600))
        defer { try? FileManager.default.removeItem(at: url) }
        await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { continuation.resume() }
            }
        }, onCancel: { exporter.cancelExport() })
        guard exporter.status == .completed, !Task.isCancelled else { return nil }
        do { try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path) } catch { return nil }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = false
        let stream = AsyncStream<String> { continuation in
            let task = speech.recognitionTask(with: request) { result, error in
                if let result, result.isFinal { continuation.yield(String(result.bestTranscription.formattedString.prefix(12000))); continuation.finish() }
                else if error != nil { continuation.finish() }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return await withTaskGroup(of: String?.self) { group in
            group.addTask { for await value in stream { return value }; return nil }
            group.addTask { do { try await Task.sleep(for: .seconds(25)) } catch {}; return nil }
            let result = await group.next() ?? nil; group.cancelAll(); return result
        }
    }
}
