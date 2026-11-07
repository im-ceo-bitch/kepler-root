#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
struct ListenView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var playback: PlaybackController
    let onImport: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if library.tracks.isEmpty {
                        EmptyMusicView(title: "Твоя музыка начинается здесь",
                                       detail: "Добавь первые треки и создай собственную коллекцию.",
                                       action: onImport)
                            .padding(.top, 62)
                    } else {
                        header
                        if !library.recentlyPlayed.isEmpty {
                            songSection(title: "Продолжить слушать", songs: Array(library.recentlyPlayed.prefix(4)))
                        }
                        songSection(title: "Недавно добавленные", songs: Array(library.recentlyAdded.prefix(6)))
                        if !library.favorites.isEmpty {
                            songSection(title: "Любимые", songs: Array(library.favorites.prefix(4)))
                        }
                        if !library.playlists.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Мои плейлисты").font(.title2.bold())
                                ForEach(library.playlists.prefix(4)) { playlist in
                                    NavigationLink {
                                        PlaylistDetailView(id: playlist.id)
                                    } label: {
                                        Label(playlist.name, systemImage: "music.note.list")
                                            .font(.body.weight(.medium))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding()
                                            .background(SpyderStyle.card, in: RoundedRectangle(cornerRadius: 16))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .background(SpyderStyle.background)
            .navigationTitle("Слушать")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onImport) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Добавить музыку")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Настройки")
                }
            }
        }
    }

    private var header: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    if let first = library.recentlyAdded.first {
                        playback.play(first, in: library.recentlyAdded, library: library)
                    }
                } label: {
                    Label("Слушать всё", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(SpyderStyle.red)

                Button(action: onImport) {
                    Image(systemName: "square.and.arrow.down")
                        .frame(width: 38, height: 36)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Импортировать музыку")
            }
        }
        .padding(.top, 8)
    }

    private func songSection(title: String, songs: [MusicTrack]) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title).font(.title2.bold())
            ForEach(songs) { song in
                TrackRow(track: song, queue: songs)
            }
        }
    }
}
#endif
