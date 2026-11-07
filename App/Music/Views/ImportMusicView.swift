#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

@available(iOS 26.0, *)
struct ImportMusicView: View {
    @EnvironmentObject private var library: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var filePicker = false
    @State private var urlInput = ""
    @State private var working = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        filePicker = true
                    } label: {
                        Label("Выбрать аудиофайлы", systemImage: "folder")
                    }
                    .disabled(working)
                } header: {
                    Text("С устройства")
                } footer: {
                    Text("MP3, M4A, AAC, WAV, AIFF и CAF. Файлы копируются в приватную медиатеку приложения.")
                }

                Section {
                    TextField("https://example.com/music.mp3", text: $urlInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await downloadFile() }
                    } label: {
                        Label("Импортировать аудиофайл", systemImage: "arrow.down.circle")
                    }
                    .disabled(working || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Прямая ссылка")
                } footer: {
                    Text("Поддерживаются только прямые HTTPS-ссылки на аудиофайлы с разрешением на скачивание. Ссылки на страницы YouTube и стриминговых сервисов не являются аудиофайлами.")
                }

                if working {
                    Section { ProgressView("Импортируем музыку…") }
                }
                if let successMessage {
                    Section { Label(successMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green) }
                }
            }
            .navigationTitle("Добавить музыку")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
            .fileImporter(isPresented: $filePicker, allowedContentTypes: [.audio],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    working = true
                    do {
                        let count = try library.importFiles(urls)
                        successMessage = "Добавлено треков: \(count)"
                    } catch { errorMessage = error.localizedDescription }
                    working = false
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .alert("Ошибка импорта", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Неизвестная ошибка")
            }
        }
    }

    private func downloadFile() async {
        working = true
        defer { working = false }
        do {
            try await library.importRemoteAudio(urlInput)
            successMessage = "Аудиофайл добавлен в медиатеку"
            urlInput = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
#endif
