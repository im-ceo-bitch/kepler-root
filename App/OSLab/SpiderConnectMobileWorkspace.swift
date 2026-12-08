#if os(iOS)
import SwiftUI

struct SpiderConnectMobileWorkspace: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: "cable.connector").font(.system(size: 44))
                    Text("Spider Connect").font(.largeTitle.bold())
                    Text("Подключение и обновление Spyder OS").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Локальная USB-установка — macOS", systemImage: "desktopcomputer").font(.headline)
                        Text("На iPhone нет доступа к Heimdall и USB-прошивке Samsung. Используйте существующую локальную инженерную сборку Spider Connect на Mac. Здесь не выполняются команды прошивки и не запрашиваются ключи.").foregroundStyle(.secondary)
                        Text("Build Spider Connect.command").font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(20).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 26))
                    Button { dismiss() } label: { Label("Вернуться к Spyder Root и OS Lab", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                }.padding(24)
            }.navigationTitle("Spider Connect").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }.onChange(of: phase) { _, next in if next == .background { dismiss() } }
    }
}
#endif
