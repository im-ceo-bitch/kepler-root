#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
struct TrackDetailsEditorView: View {
    @EnvironmentObject private var library: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    let track: MusicTrack
    @State private var title: String
    @State private var artist: String
    @State private var album: String

    init(track: MusicTrack) {
        self.track = track
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist)
        _album = State(initialValue: track.album)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Информация о треке") {
                    TextField("Название", text: $title)
                    TextField("Исполнитель", text: $artist)
                    TextField("Альбом", text: $album)
                }
            }
            .navigationTitle("Редактировать")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Сохранить") {
                        library.updateMetadata(track.id, title: title, artist: artist, album: album)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
#endif
