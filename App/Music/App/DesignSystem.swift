#if os(iOS)
import SwiftUI

// Liquid Glass comes from system controls and modifiers, never a custom blur imitation.
@available(iOS 26.0, *)
enum SpyderStyle {
    static let red = Color(red: 0.776, green: 0.0, blue: 0.086)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let background = Color(uiColor: .systemGroupedBackground)
}

@available(iOS 26.0, *)
struct TrackArtwork: View {
    var size: CGFloat = 54
    var cornerRadius: CGFloat = 12

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(LinearGradient(colors: [Color(red: 0.39, green: 0.055, blue: 0.10),
                                              Color(red: 0.12, green: 0.09, blue: 0.12)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "music.note")
                .font(.system(size: size * 0.30, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Обложка отсутствует")
    }
}

@available(iOS 26.0, *)
struct EmptyMusicView: View {
    let title: String
    let detail: String
    let action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note.list")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(SpyderStyle.red)
            Text(title).font(.title3.bold()).multilineTextAlignment(.center)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let action {
                Button("Добавить музыку", action: action)
                    .buttonStyle(.glassProminent)
                    .tint(SpyderStyle.red)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(26)
    }
}
#endif
