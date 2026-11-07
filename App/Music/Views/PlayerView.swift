#if os(iOS)
import SwiftUI
import AVKit

@available(iOS 26.0, *)
struct PlayerView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false
    @State private var isDraggingSeek = false
    @State private var seekValue: Double = 0

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 24) {
                Capsule()
                    .fill(.secondary.opacity(0.4))
                    .frame(width: 36, height: 5)
                    .padding(.top, 10)
                    .onTapGesture { dismiss() }
                HStack {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Свернуть плеер")
                    Spacer()
                    Text("СЕЙЧАС ИГРАЕТ")
                        .font(.caption.weight(.semibold))
                        .tracking(1.5)
                    Spacer()
                    Menu {
                        if let track = playback.currentTrack {
                            Button(track.isFavorite ? "Убрать из любимых" : "В любимые",
                                   systemImage: "heart") {
                                library.toggleFavorite(track.id)
                            }
                            if !library.playlists.isEmpty {
                                Menu("Добавить в плейлист") {
                                    ForEach(library.playlists) { playlist in
                                        Button(playlist.name) { library.add(track.id, to: playlist.id) }
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .buttonStyle(.glass)
                }
                .padding(.horizontal, 20)

                Spacer(minLength: 0)
                TrackArtwork(size: min(geometry.size.width - 64, geometry.size.height * 0.41),
                             cornerRadius: 22)
                    .shadow(color: .black.opacity(0.24), radius: 24, y: 12)
                    .accessibilityAddTraits(.isImage)
                Spacer(minLength: 0)

                if let track = playback.currentTrack {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(track.title).font(.title2.bold()).lineLimit(2)
                            Text(track.artist).font(.body).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            library.toggleFavorite(track.id)
                        } label: {
                            Image(systemName: library.tracks.first(where: { $0.id == track.id })?.isFavorite == true
                                  ? "heart.fill" : "heart")
                                .font(.title3)
                                .foregroundStyle(SpyderStyle.red)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Избранное")
                    }
                }

                VStack(spacing: 5) {
                    Slider(value: Binding(
                        get: { isDraggingSeek ? seekValue : playback.currentTime },
                        set: { seekValue = $0; isDraggingSeek = true }
                    ), in: 0...max(1, playback.duration)) { editing in
                        if !editing {
                            playback.seek(to: seekValue)
                            isDraggingSeek = false
                        }
                    }
                    .tint(SpyderStyle.red)
                    HStack {
                        Text(formatTime(isDraggingSeek ? seekValue : playback.currentTime))
                        Spacer()
                        Text("−" + formatTime(max(0, playback.duration - (isDraggingSeek ? seekValue : playback.currentTime))))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                HStack(spacing: 0) {
                    Button {
                        playback.toggleShuffle()
                    } label: {
                        Image(systemName: "shuffle")
                            .foregroundStyle(playback.isShuffled ? SpyderStyle.red : Color.primary)
                    }
                    .accessibilityLabel("Перемешивание")
                    Spacer()
                    Button {
                        playback.previous(library: library)
                    } label: { Image(systemName: "backward.end.fill") }
                    Spacer()
                    Button {
                        playback.togglePlayPause()
                    } label: {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 29, weight: .bold))
                            .frame(width: 68, height: 68)
                            .foregroundStyle(.white)
                            .background(SpyderStyle.red, in: Circle())
                    }
                    .accessibilityLabel(playback.isPlaying ? "Пауза" : "Воспроизвести")
                    Spacer()
                    Button {
                        playback.next(library: library)
                    } label: { Image(systemName: "forward.end.fill") }
                    Spacer()
                    Button {
                        playback.cycleRepeat()
                    } label: {
                        Image(systemName: playback.repeatMode.symbol)
                            .foregroundStyle(playback.repeatMode == .off ? Color.primary : SpyderStyle.red)
                    }
                    .accessibilityLabel(playback.repeatMode.label)
                }
                .font(.title3)
                .buttonStyle(.plain)

                HStack {
                    AirPlayRouteButton()
                        .frame(width: 44, height: 44)
                        .accessibilityLabel("Выбрать устройство AirPlay")
                    Spacer()
                    Button {
                        showQueue = true
                    } label: { Image(systemName: "list.bullet") }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Очередь воспроизведения")
                }
                .padding(.bottom, 10)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SpyderStyle.background)
            .animation(.smooth(duration: 0.3), value: playback.currentTrack?.id)
        }
        .presentationDragIndicator(.hidden)
        .sheet(isPresented: $showQueue) {
            QueueView()
                .environmentObject(library)
                .environmentObject(playback)
                .presentationDetents([.medium, .large])
        }
    }

    private func formatTime(_ value: TimeInterval) -> String {
        let value = Int(max(0, value.isFinite ? value : 0))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

@available(iOS 26.0, *)
struct QueueView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var playback: PlaybackController

    var body: some View {
        NavigationStack {
            List {
                ForEach(playback.queueIDs, id: \.self) { id in
                    if let track = library.tracks.first(where: { $0.id == id }) {
                        TrackRow(track: track, queue: playback.queueIDs.compactMap { queued in
                            library.tracks.first { $0.id == queued }
                        })
                    }
                }
            }
            .navigationTitle("Очередь")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

@available(iOS 26.0, *)
struct AirPlayRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.label
        view.activeTintColor = UIColor(red: 0.776, green: 0, blue: 0.086, alpha: 1)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
