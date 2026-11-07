#if os(iOS)
import SwiftUI

// Personal audio and privileged owner operations share the app shell, never credentials.
// Music remains usable without unlocking Root; all administrative actions still go through RootScene.
@available(iOS 26.0, *)
private enum WorkspaceTab: Hashable { case root, music }

@available(iOS 26.0, *)
struct RootMusicWorkspace: View {
    @State private var selectedTab: WorkspaceTab = .root
    @StateObject private var musicLibrary = MusicLibraryBridge.library
    @StateObject private var playback = PlaybackController()
    @State private var showsPlayer = false

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Root", systemImage: "shield.lefthalf.filled", value: .root) {
                RootScene()
            }
            Tab("Music", systemImage: "music.note.list", value: .music) {
                RootMusicSection()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            if selectedTab == .music && playback.currentTrack != nil {
                MiniPlayerView(onOpen: { showsPlayer = true })
            }
        }
        .environmentObject(musicLibrary)
        .environmentObject(playback)
        .sheet(isPresented: $showsPlayer) {
            PlayerView()
                .environmentObject(musicLibrary)
                .environmentObject(playback)
        }
        .alert("Воспроизведение", isPresented: Binding(
            get: { playback.lastError != nil },
            set: { if !$0 { playback.lastError = nil } }
        )) {
            Button("Понятно", role: .cancel) { playback.lastError = nil }
        } message: {
            Text(playback.lastError ?? "Неизвестная ошибка")
        }
    }
}

@available(iOS 26.0, *)
private enum MusicSection: String, CaseIterable, Identifiable {
    case listen = "Слушать", library = "Медиатека", search = "Поиск"
    var id: String { rawValue }
}

@available(iOS 26.0, *)
private struct RootMusicSection: View {
    @State private var section: MusicSection = .listen
    @State private var showsImport = false
    @AppStorage("spyder.theme") private var theme = "system"

    private var colorScheme: ColorScheme? {
        switch theme {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image("SpyderMusicBadge")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SPYDER MUSIC")
                        .font(.caption.weight(.heavy))
                        .tracking(1.4)
                    Text("Твоя музыка. Твой мир.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showsImport = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Добавить музыку")
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Picker("Раздел музыки", selection: $section) {
                ForEach(MusicSection.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            // Keep each NavigationStack mounted so switching sections preserves the route and scroll state.
            ZStack {
                ListenView(onImport: { showsImport = true })
                    .opacity(section == .listen ? 1 : 0)
                    .allowsHitTesting(section == .listen)
                    .accessibilityHidden(section != .listen)
                LibraryView(onImport: { showsImport = true })
                    .opacity(section == .library ? 1 : 0)
                    .allowsHitTesting(section == .library)
                    .accessibilityHidden(section != .library)
                SearchView(onImport: { showsImport = true })
                    .opacity(section == .search ? 1 : 0)
                    .allowsHitTesting(section == .search)
                    .accessibilityHidden(section != .search)
            }
        }
        .tint(SpyderStyle.red)
        .preferredColorScheme(colorScheme)
        .sheet(isPresented: $showsImport) {
            ImportMusicView()
        }
    }
}
#endif
