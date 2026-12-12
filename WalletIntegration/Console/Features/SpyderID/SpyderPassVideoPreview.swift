import SwiftUI
import AVKit
import UniformTypeIdentifiers

/// A user-opened local preview. No automatic playback, no network, remove the protected temporary original on dismissal.
struct PassVideoPreview: View {
    let data: Data
    let name: String
    @Environment(\.scenePhase) private var phase
    @State private var player: AVPlayer?
    @State private var url: URL?
    @State private var failed = false
    static func supports(_ name: String?) -> Bool {
        guard let name, let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return false }
        return type.conforms(to: .movie)
    }
    var body: some View {
        VStack {
            if let player { VideoPlayer(player: player).frame(height: 260) }
            else { Button(sidText("Открыть видео", "Open video")) { prepare() }.buttonStyle(SpyderActionButtonStyle(.secondary)) }
            if failed { Text(sidText("Не удалось открыть видео", "Could not open video")).font(.footnote) }
        }.onDisappear { close() }.onChange(of: phase) { _, value in if value != .active { close() } }
    }
    private func prepare() {
        guard phase == .active, player == nil, data.count <= 10 * 1024 * 1024 else { return }
        guard let directory = try? PassTemporaryMedia.directory() else { failed = true; return }
        let target = directory.appendingPathComponent("Original").appendingPathExtension((name as NSString).pathExtension)
        do {
            try data.write(to: target, options: [.atomic, .completeFileProtection])
            url = target; player = AVPlayer(url: target); failed = false
        } catch { try? FileManager.default.removeItem(at: directory); failed = true }
    }
    private func close() { player?.pause(); player = nil; if let url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }; url = nil }
}
