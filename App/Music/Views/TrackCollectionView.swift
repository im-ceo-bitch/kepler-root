#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
enum TrackCollectionFilter {
    case all, favorites, artist(String), album(String)
}

@available(iOS 26.0, *)
struct TrackCollectionView: View {
    @EnvironmentObject private var library: MusicLibrary
    let title: String
    let filter: TrackCollectionFilter

    private var songs: [MusicTrack] {
        switch filter {
        case .all: library.recentlyAdded
        case .favorites: library.favorites
        case .artist(let value): library.tracks.filter { $0.artist == value }
        case .album(let value): library.tracks.filter { $0.album == value }
        }
    }

    var body: some View {
        Group {
            if songs.isEmpty {
                EmptyMusicView(title: "Здесь пока пусто", detail: "Добавь музыку в свою коллекцию.", action: nil)
            } else {
                List {
                    ForEach(songs) { song in
                        TrackRow(track: song, queue: songs)
                    }
                }
            }
        }
        .navigationTitle(title)
    }
}
#endif
