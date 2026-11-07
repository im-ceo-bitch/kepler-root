#if os(iOS)
import Foundation

struct MusicTrack: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var artist: String
    var album: String
    let fileName: String
    let addedAt: Date
    var duration: TimeInterval
    var isFavorite: Bool
    var playCount: Int
    var lastPlayedAt: Date?

    init(id: UUID = UUID(), title: String, artist: String = "Неизвестный исполнитель",
         album: String = "", fileName: String, duration: TimeInterval) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.fileName = fileName
        self.addedAt = Date()
        self.duration = duration
        self.isFavorite = false
        self.playCount = 0
        self.lastPlayedAt = nil
    }
}
#endif
