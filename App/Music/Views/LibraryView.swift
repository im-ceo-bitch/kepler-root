#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
struct LibraryView: View {
    @EnvironmentObject private var library: MusicLibrary
    let onImport: () -> Void
    @State private var isCreatingPlaylist = false
    @State private var playlistName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        TrackCollectionView(title: "Все песни", filter: .all)
                    } label: {
                        category("Все песни", "music.note", count: library.tracks.count)
                    }
                    NavigationLink {
                        TrackCollectionView(title: "Любимые", filter: .favorites)
                    } label: {
                        category("Любимые", "heart", count: library.favorites.count)
                    }
                    NavigationLink {
                        ArtistsView()
                    } label: {
                        category("Исполнители", "person.2", count: library.artists.count)
                    }
                    NavigationLink {
                        AlbumsView()
                    } label: {
                        category("Альбомы", "square.stack", count: library.albums.count)
                    }
                }
                Section("Плейлисты") {
                    if library.playlists.isEmpty {
                        Text("Создай первый плейлист через +")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(library.playlists) { playlist in
                            NavigationLink {
                                PlaylistDetailView(id: playlist.id)
                            } label: {
                                category(playlist.name, "music.note.list", count: playlist.trackIDs.count)
                            }
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { library.playlists[$0].id }
                            ids.forEach { library.removePlaylist(id: $0) }
                        }
                    }
                }
            }
            .navigationTitle("Медиатека")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Импортировать аудио", systemImage: "square.and.arrow.down", action: onImport)
                        Button("Новый плейлист", systemImage: "text.badge.plus") {
                            isCreatingPlaylist = true
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Добавить")
                }
            }
            .alert("Новый плейлист", isPresented: $isCreatingPlaylist) {
                TextField("Название плейлиста", text: $playlistName)
                Button("Создать") {
                    library.createPlaylist(name: playlistName)
                    playlistName = ""
                }
                Button("Отмена", role: .cancel) { playlistName = "" }
            } message: {
                Text("Придумай название для своей коллекции")
            }
        }
    }

    private func category(_ title: String, _ symbol: String, count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(SpyderStyle.red)
                .frame(width: 30)
            Text(title)
            Spacer()
            Text("\(count)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

@available(iOS 26.0, *)
struct ArtistsView: View {
    @EnvironmentObject private var library: MusicLibrary
    var body: some View {
        List(library.artists, id: \.self) { name in
            NavigationLink(name) {
                TrackCollectionView(title: name, filter: .artist(name))
            }
        }
        .navigationTitle("Исполнители")
    }
}

@available(iOS 26.0, *)
struct AlbumsView: View {
    @EnvironmentObject private var library: MusicLibrary
    var body: some View {
        List(library.albums, id: \.self) { name in
            NavigationLink(name) {
                TrackCollectionView(title: name, filter: .album(name))
            }
        }
        .navigationTitle("Альбомы")
    }
}
#endif
