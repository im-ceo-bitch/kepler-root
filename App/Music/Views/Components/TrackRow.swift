#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
struct TrackRow: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var playback: PlaybackController
    let track: MusicTrack
    let queue: [MusicTrack]
    var playlistID: UUID? = nil
    @State private var showEditor = false

    var body: some View {
        Button {
            playback.play(track, in: queue, library: library)
        } label: {
            HStack(spacing: 12) {
                TrackArtwork(size: 48, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .foregroundStyle(.primary)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if playback.currentTrack?.id == track.id && playback.isPlaying {
                    Image(systemName: "waveform")
                        .foregroundStyle(SpyderStyle.red)
                        .accessibilityLabel("Сейчас играет")
                }
                if track.isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(SpyderStyle.red)
                }
                Image(systemName: "ellipsis")
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                library.toggleFavorite(track.id)
            } label: {
                Label(track.isFavorite ? "Убрать из любимых" : "В любимые",
                      systemImage: track.isFavorite ? "heart.slash" : "heart")
            }
            Button("Редактировать информацию", systemImage: "pencil") {
                showEditor = true
            }
            if !library.playlists.isEmpty {
                Menu("Добавить в плейлист", systemImage: "text.badge.plus") {
                    ForEach(library.playlists) { playlist in
                        Button(playlist.name) { library.add(track.id, to: playlist.id) }
                    }
                }
            }
            if let playlistID {
                Button("Убрать из плейлиста", systemImage: "minus.circle") {
                    library.remove(track.id, from: playlistID)
                }
            }
            Button(role: .destructive) {
                if playback.currentTrack?.id == track.id { playback.stop() }
                library.deleteTrack(track.id)
            } label: {
                Label("Удалить файл из медиатеки", systemImage: "trash")
            }
        }
        .sheet(isPresented: $showEditor) {
            TrackDetailsEditorView(track: track)
                .environmentObject(library)
        }
    }
}
#endif
