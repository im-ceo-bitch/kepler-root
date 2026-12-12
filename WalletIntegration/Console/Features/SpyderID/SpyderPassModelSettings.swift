import SwiftUI
import UniformTypeIdentifiers

struct PassModelSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var importing = false
    @State private var busy = false
    @State private var status = PassLocalPlanner.status
    @State private var message: String?
    @State private var job: Task<Void, Never>?
    var body: some View {
        SIDPage {
            Text(sidText("Локальный интеллект", "Local intelligence")).font(.largeTitle.bold())
            Label(status, systemImage: "cpu")
            Text(sidText("Vision и локальный поиск доступны без LLM. Для компактной модели Qwen требуется отдельная сборка с llama.cpp и проверенный GGUF-файл. Секреты не отправляются в облако.", "Vision and local search work without an LLM. Qwen requires a llama.cpp-enabled build and a trusted GGUF file. Secrets are never uploaded.")).foregroundStyle(WalletTheme.secondary)
            if PassLocalPlanner.customRuntimeAvailable {
                Button(sidText("Импортировать модель", "Import model")) { importing = true }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(busy)
                if PassLocalPlanner.customModelInstalled {
                    Button(sidText("Проверить интеллект", "Test intelligence")) { test() }.disabled(busy)
                }
            }
            if busy { ProgressView() }
            if let message { Text(message).font(.footnote) }
        }.navigationTitle("Pass Intelligence").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(sidText("Готово", "Done")) { dismiss() } } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            busy = true; job = Task { @MainActor in
                defer { busy = false }
                do { try await PassLocalPlanner.install(from: url); status = PassLocalPlanner.status; message = sidText("Файл установлен. Выполни тест модели.", "File installed. Run the model test.") }
                catch { message = sidText("Не удалось установить модель.", "Could not install model.") }
            }
        }.onDisappear { job?.cancel() }.onChange(of: phase) { _, value in if value == .background { job?.cancel(); dismiss() } }
    }
    private func test() {
        busy = true; job = Task { @MainActor in
            defer { busy = false }
            let result = await PassLocalPlanner.plan("Find my travel document", media: false)
            message = result?.action == "search" ? sidText("Локальная модель ответила на тест.", "Local model answered the test.") : sidText("Тест не пройден. Проверь модель.", "Test failed. Check model.")
        }
    }
}
