import SwiftUI

/// Local statistics and real existing export routes. Unimplemented providers are not switches.
struct SpyderPassDataView: View {
    @EnvironmentObject private var store: SpyderIDStore
    private var assets: [SpyderIDRecord] { store.records.filter { $0.fileData != nil } }
    private var assetBytes: Int64 { assets.reduce(0) { $0 + Int64($1.fileData?.count ?? 0) } }
    var body: some View {
        SIDPage {
            if store.unlocked {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "externaldrive.fill").font(.largeTitle).foregroundStyle(WalletTheme.accentText)
                    Text(sidText("Твои данные.", "Your data.")).font(.largeTitle.weight(.semibold))
                    Text(sidText("Твоя цифровая собственность", "Your digital property")).font(.subheadline)
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading) {
                            Text("\(store.records.count)").font(.title.bold()).monospacedDigit()
                            Text(sidText("Записи", "Records")).font(.caption)
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .leading) {
                            Text("\(assets.count)").font(.title.bold()).monospacedDigit()
                            Text(sidText("Вложения", "Attachments")).font(.caption)
                        }
                    }
                    Text(ByteCountFormatter.string(fromByteCount: assetBytes, countStyle: .file) + " · " + sidText("оригиналы файлов", "original files")).font(.footnote)
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(WalletTheme.onInk)
                    .background(WalletTheme.ink, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
                Text(sidText("Хранилища", "Storage")).font(.title2.bold())
                status("iphone", sidText("На устройстве", "On device"), sidText("Локальное шифрование", "Local encryption"))
                NavigationLink(value: SIDVaultRoute.cloud) { HStack { status("icloud", "iCloud Sync", PassCloudAvailability.enabled ? (store.passAutoStatus ?? sidText("Настройки и состояние", "Settings and status")) : sidText("Временно отключено", "Temporarily disabled")); Image(systemName: "chevron.right") } }.buttonStyle(.plain)
                NavigationLink(value: SIDVaultRoute.drive) { HStack { status("externaldrive", "Vault Drive", sidText("История и инкрементальные копии", "History and incremental backups")); Image(systemName: "chevron.right") } }.buttonStyle(.plain)
                Text(sidText("Управление", "Manage")).font(.title2.bold())
                NavigationLink(value: SIDVaultRoute.backup) {
                    HStack { Label(sidText("Экспорт и импорт", "Export and import"), systemImage: "arrow.up.arrow.down"); Spacer(); Image(systemName: "chevron.right") }
                }.buttonStyle(SpyderActionButtonStyle(.secondary))
                NavigationLink(value: SIDVaultRoute.security) {
                    HStack { Label(sidText("Безопасность и восстановление", "Security and recovery"), systemImage: "shield"); Spacer(); Image(systemName: "chevron.right") }
                }.buttonStyle(SpyderActionButtonStyle(.secondary))
                NavigationLink { PassMigrationView().environmentObject(store) } label: { HStack { Label(sidText("Смена устройства", "Change device"), systemImage: "iphone.and.arrow.forward"); Spacer(); Image(systemName: "chevron.right") } }.buttonStyle(SpyderActionButtonStyle(.secondary))
                Text(sidText("Резервная копия и синхронизация — разные функции. Храните ключ восстановления отдельно от файла.", "Backup and sync are different. Keep your recovery key separately from the file.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            }
        }.navigationTitle(sidText("Данные", "Data")).navigationBarTitleDisplayMode(.inline)
            .privacySensitive().modifier(SIDPrivacyShield())
    }
    private func status(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(WalletTheme.accentText).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 4) { Text(title).font(.headline); Text(detail).font(.subheadline).foregroundStyle(WalletTheme.secondary) }
            Spacer(minLength: 0)
        }.frame(minHeight: 52)
    }
}
