#if os(iOS)
import Foundation
import AVFoundation
import Combine

@MainActor
final class MusicLibrary: ObservableObject {
    @Published private(set) var tracks: [MusicTrack] = []
    @Published private(set) var playlists: [MusicPlaylist] = []

    private struct Snapshot: Codable {
        let tracks: [MusicTrack]
        let playlists: [MusicPlaylist]
    }

    private let fileManager = FileManager.default
    private let libraryURL: URL
    private let audioDirectory: URL

    init() {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        libraryURL = documents.appendingPathComponent("music-library.json")
        audioDirectory = documents.appendingPathComponent("Audio", isDirectory: true)
        try? fileManager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: libraryURL),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            tracks = saved.tracks
            playlists = saved.playlists
        }
    }

    var recentlyAdded: [MusicTrack] {
        tracks.sorted { $0.addedAt > $1.addedAt }
    }

    var recentlyPlayed: [MusicTrack] {
        tracks.filter { $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
    }

    var favorites: [MusicTrack] { tracks.filter(\.isFavorite) }

    var artists: [String] {
        Array(Set(tracks.map(\.artist))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var albums: [String] {
        Array(Set(tracks.map(\.album).filter { !$0.isEmpty }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var storageBytes: Int64 {
        tracks.reduce(0) { total, track in
            let file = fileURL(for: track)
            let attrs = try? fileManager.attributesOfItem(atPath: file.path)
            return total + ((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    func fileURL(for track: MusicTrack) -> URL {
        audioDirectory.appendingPathComponent(track.fileName)
    }

    func createPlaylist(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        playlists.append(MusicPlaylist(name: clean))
        save()
    }

    func removePlaylist(id: UUID) {
        playlists.removeAll { $0.id == id }
        save()
    }

    func tracks(in playlist: MusicPlaylist) -> [MusicTrack] {
        playlist.trackIDs.compactMap { id in tracks.first { $0.id == id } }
    }

    func add(_ trackID: UUID, to playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }),
              tracks.contains(where: { $0.id == trackID }),
              !playlists[index].trackIDs.contains(trackID) else { return }
        playlists[index].trackIDs.append(trackID)
        save()
    }

    func remove(_ trackID: UUID, from playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].trackIDs.removeAll { $0 == trackID }
        save()
    }

    func toggleFavorite(_ id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].isFavorite.toggle()
        save()
    }

    func updateMetadata(_ id: UUID, title: String, artist: String, album: String) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        tracks[index].title = cleanTitle
        tracks[index].artist = cleanArtist.isEmpty ? "Неизвестный исполнитель" : cleanArtist
        tracks[index].album = album.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func markPlayed(_ id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].playCount += 1
        tracks[index].lastPlayedAt = Date()
        save()
    }

    func deleteTrack(_ id: UUID) {
        guard let track = tracks.first(where: { $0.id == id }) else { return }
        try? fileManager.removeItem(at: fileURL(for: track))
        tracks.removeAll { $0.id == id }
        for index in playlists.indices {
            playlists[index].trackIDs.removeAll { $0 == id }
        }
        save()
    }

    // The picker provides security-scoped URLs. Copy the actual audio into our sandbox.
    func importFiles(_ urls: [URL]) throws -> Int {
        var imported = 0
        for url in urls {
            let accessGranted = url.startAccessingSecurityScopedResource()
            defer { if accessGranted { url.stopAccessingSecurityScopedResource() } }
            try importOne(url, displayName: url.lastPathComponent)
            imported += 1
        }
        return imported
    }

    func importRemoteAudio(_ text: String) async throws {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              let ext = url.pathExtension.lowercased().nilIfEmpty,
              ["mp3", "m4a", "aac", "wav", "aiff", "caf"].contains(ext) else {
            throw LibraryError.invalidAudioLink
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let (temporary, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw LibraryError.downloadFailed
        }
        try importOne(temporary, displayName: url.lastPathComponent)
    }

    private func importOne(_ source: URL, displayName: String) throws {
        let info = try fileManager.attributesOfItem(atPath: source.path)
        let bytes = (info[.size] as? NSNumber)?.int64Value ?? 0
        guard bytes > 0, bytes <= 100_000_000 else { throw LibraryError.invalidFileSize }

        let original = URL(fileURLWithPath: displayName)
        let ext = original.pathExtension.lowercased()
        guard ["mp3", "m4a", "aac", "wav", "aiff", "aif", "caf"].contains(ext) else {
            throw LibraryError.unsupportedFormat
        }
        let uniqueName = "\(UUID().uuidString).\(ext)"
        let target = audioDirectory.appendingPathComponent(uniqueName)
        try fileManager.copyItem(at: source, to: target)
        do {
            let player = try AVAudioPlayer(contentsOf: target)
            guard player.duration > 0 else { throw LibraryError.unsupportedFormat }
            let title = original.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "_", with: " ")
            tracks.insert(MusicTrack(title: title, fileName: uniqueName,
                                     duration: player.duration), at: 0)
            save()
        } catch {
            try? fileManager.removeItem(at: target)
            throw error
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(Snapshot(tracks: tracks, playlists: playlists))
            try data.write(to: libraryURL, options: .atomic)
        } catch {
            print("Spyder Music: library save failed: \(error.localizedDescription)")
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

enum LibraryError: LocalizedError {
    case unsupportedFormat, invalidFileSize, invalidAudioLink, downloadFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "Формат аудио не поддерживается. Выбери MP3, M4A, AAC, WAV, AIFF или CAF."
        case .invalidFileSize: "Файл пустой или больше 100 МБ."
        case .invalidAudioLink: "Нужна прямая HTTPS-ссылка на аудиофайл MP3, M4A, AAC, WAV, AIFF или CAF."
        case .downloadFailed: "Не удалось загрузить аудиофайл."
        }
    }
}
#endif
