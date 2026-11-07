#if os(iOS)
import Foundation

struct MusicPlaylist: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    let createdAt: Date

    init(name: String) {
        id = UUID()
        self.name = name
        trackIDs = []
        createdAt = Date()
    }
}
#endif
