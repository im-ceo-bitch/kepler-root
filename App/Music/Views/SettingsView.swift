#if os(iOS)
import SwiftUI

@available(iOS 26.0, *)
struct SettingsView: View {
    @EnvironmentObject private var library: MusicLibrary
    @AppStorage("spyder.theme") private var theme = "system"

    var body: some View {
        Form {
            Section("Внешний вид") {
                Picker("Тема приложения", selection: $theme) {
                    Text("Системная").tag("system")
                    Text("Светлая").tag("light")
                    Text("Тёмная").tag("dark")
                }
            }
            Section("Моя медиатека") {
                LabeledContent("Треки", value: "\(library.tracks.count)")
                LabeledContent("Плейлисты", value: "\(library.playlists.count)")
                LabeledContent("Файлы на устройстве", value: ByteCountFormatter.string(
                    fromByteCount: library.storageBytes, countStyle: .file))
            }
            Section("Синхронизация") {
                Label("iCloud — следующий этап", systemImage: "icloud")
                    .foregroundStyle(.secondary)
                Text("Сейчас музыка хранится локально на этом iPhone. Облачная синхронизация ещё не включена.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("О приложении") {
                LabeledContent("Spyder Music", value: "0.1.0")
                LabeledContent("Дизайн", value: "Native Liquid Glass")
            }
        }
        .navigationTitle("Настройки")
    }
}
#endif
