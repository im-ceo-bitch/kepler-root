#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
struct MiniPlayerView: View {
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let onOpen: () -> Void

    var body: some View {
        if let song = playback.currentTrack {
            HStack(spacing: 10) {
                Button(action: onOpen) {
                    HStack(spacing: 10) {
                        TrackArtwork(size: placement == .inline ? 32 : 42, cornerRadius: 8)
                        if placement != .inline {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(song.artist).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: playback.togglePlayPause) {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.isPlaying ? "Пауза" : "Воспроизвести")
                if placement != .inline {
                    Button { playback.next(library: MusicLibraryBridge.library) } label: {
                        Image(systemName: "forward.end.fill")
                            .frame(width: 27, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Следующий трек")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }
}
#endif
