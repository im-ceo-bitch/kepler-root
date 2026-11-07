#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
struct PlaylistDetailView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var playback: PlaybackController
    let id: UUID

    private var playlist: MusicPlaylist? { library.playlists.first { $0.id == id } }
    private var songs: [MusicTrack] {
        guard let playlist else { return [] }
        return library.tracks(in: playlist)
    }

    var body: some View {
        Group {
            if songs.isEmpty {
                EmptyMusicView(title: "В плейлисте пока нет музыки",
                               detail: "У любой песни открой контекстное меню и выбери «Добавить в плейлист».",
                               action: nil)
            } else {
                List {
                    Section {
                        Button {
                            if let first = songs.first {
                                playback.play(first, in: songs, library: library)
                            }
                        } label: {
                            Label("Слушать плейлист", systemImage: "play.fill")
                                .font(.headline)
                                .foregroundStyle(SpyderStyle.red)
                        }
                    }
                    Section {
                        ForEach(songs) { song in
                            TrackRow(track: song, queue: songs, playlistID: id)
                        }
                    }
                }
            }
        }
        .navigationTitle(playlist?.name ?? "Плейлист")
    }
}
#endif
