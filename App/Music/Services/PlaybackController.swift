#if os(iOS)
import Foundation
import AVFoundation
import MediaPlayer
import Combine

@MainActor
final class PlaybackController: ObservableObject {
    enum RepeatMode: Int, CaseIterable {
        case off, all, one
        var symbol: String { self == .one ? "repeat.1" : "repeat" }
        var label: String {
            switch self {
            case .off: "Повтор выключен"
            case .all: "Повтор очереди"
            case .one: "Повтор трека"
            }
        }
    }

    @Published private(set) var currentTrack: MusicTrack?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var queueIDs: [UUID] = []
    @Published private(set) var isShuffled = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published var lastError: String?

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var originalQueueIDs: [UUID] = []

    init() {
        configureRemoteCommands()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshProgress() }
        }
    }

    func play(_ track: MusicTrack, in collection: [MusicTrack], library: MusicLibrary) {
        let ids = collection.map(\.id)
        originalQueueIDs = ids.contains(track.id) ? ids : [track.id]
        queueIDs = originalQueueIDs
        if isShuffled { shuffleRemaining(after: track.id) }
        start(track, library: library)
    }

    private func start(_ track: MusicTrack, library: MusicLibrary) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
            let audio = try AVAudioPlayer(contentsOf: library.fileURL(for: track))
            audio.prepareToPlay()
            guard audio.play() else { throw LibraryError.unsupportedFormat }
            player?.stop()
            player = audio
            currentTrack = track
            currentTime = 0
            duration = audio.duration
            isPlaying = true
            library.markPlayed(track.id)
            updateNowPlaying()
        } catch {
            lastError = "Не удалось воспроизвести трек: \(error.localizedDescription)"
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            isPlaying = player.play()
        }
        updateNowPlaying()
    }

    func stop() {
        player?.stop()
        player = nil
        currentTrack = nil
        currentTime = 0
        duration = 0
        queueIDs = []
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func seek(to seconds: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(0, seconds), player.duration)
        currentTime = player.currentTime
        updateNowPlaying()
    }

    func next(library: MusicLibrary) {
        advance(library: library, automatic: false)
    }

    func previous(library: MusicLibrary) {
        if currentTime > 3 { seek(to: 0); return }
        guard let id = currentTrack?.id, let index = queueIDs.firstIndex(of: id) else { return }
        let previousIndex = index > 0 ? index - 1 : (repeatMode == .all ? queueIDs.count - 1 : 0)
        if let track = library.tracks.first(where: { $0.id == queueIDs[previousIndex] }) {
            start(track, library: library)
        }
    }

    func toggleShuffle() {
        isShuffled.toggle()
        if let id = currentTrack?.id {
            if isShuffled { shuffleRemaining(after: id) }
            else { queueIDs = originalQueueIDs }
        }
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
    }

    private func shuffleRemaining(after id: UUID) {
        queueIDs = [id] + originalQueueIDs.filter { $0 != id }.shuffled()
    }

    private func refreshProgress() {
        guard let player else { return }
        currentTime = player.currentTime
        if isPlaying && !player.isPlaying {
            advance(library: MusicLibraryBridge.library, automatic: true)
        }
    }

    private func advance(library: MusicLibrary, automatic: Bool) {
        guard let id = currentTrack?.id, let index = queueIDs.firstIndex(of: id) else { return }
        if automatic && repeatMode == .one {
            seek(to: 0)
            isPlaying = player?.play() ?? false
            updateNowPlaying()
            return
        }
        let nextIndex = index + 1
        if nextIndex < queueIDs.count,
           let track = library.tracks.first(where: { $0.id == queueIDs[nextIndex] }) {
            start(track, library: library)
        } else if repeatMode == .all, let first = queueIDs.first,
                  let track = library.tracks.first(where: { $0.id == first }) {
            start(track, library: library)
        } else {
            isPlaying = false
            player?.stop()
            player?.currentTime = 0
            currentTime = 0
            updateNowPlaying()
        }
    }

    private func updateNowPlaying() {
        guard let track = currentTrack else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
    }

    private func configureRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if self?.isPlaying == false { self?.togglePlayPause() }
            }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if self?.isPlaying == true { self?.togglePlayPause() }
            }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next(library: MusicLibraryBridge.library) }
            return .success
        }
        commands.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous(library: MusicLibraryBridge.library) }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }
}

@MainActor
enum MusicLibraryBridge {
    static let library = MusicLibrary()
}
#endif
