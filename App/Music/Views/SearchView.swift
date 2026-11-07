#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
struct SearchView: View {
    @EnvironmentObject private var library: MusicLibrary
    @State private var query = ""
    let onImport: () -> Void

    private var matches: [MusicTrack] {
        guard !query.isEmpty else { return library.recentlyAdded }
        return library.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.artist.localizedCaseInsensitiveContains(query) ||
            $0.album.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.tracks.isEmpty {
                    EmptyMusicView(title: "Найди свою музыку",
                                   detail: "Добавь аудиофайлы, чтобы искать по названию, исполнителю и альбому.",
                                   action: onImport)
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List {
                        ForEach(matches) { song in
                            TrackRow(track: song, queue: matches)
                        }
                    }
                }
            }
            .navigationTitle("Поиск")
            .searchable(text: $query, prompt: "Песня, исполнитель или альбом")
        }
    }
}
#endif
