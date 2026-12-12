import SwiftUI

/// Only persisted public transaction metadata. Never publishes or re-signs a transaction.
struct WalletDirectTransferStatusView: View {
    @EnvironmentObject private var transfers: WalletUSDTTransferStore
    @EnvironmentObject private var access: WalletAccess
    @Environment(\.scenePhase) private var scenePhase
    let record: WalletUSDTTransferRecord
    var privacyHidden = false
    private var status: LocalizedStringKey {
        switch record.stage {
        case .prepared: return "Подготовлено, не отправлено"
        case .reserved, .resultUnknown: return "Результат отправки неизвестен"
        case .acknowledged: return "Принято RPC или обнаружено в сети · ожидание финализации"
        case .confirmed: return record.final ? "Финализировано в Ethereum" : "Ожидает проверки финализации"
        case .reverted: return record.final ? "Транзакция завершилась ошибкой" : "Ошибка в блоке · ожидание финализации"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(privacyHidden ? "••••" : record.intent.amount + " " + record.intent.asset.rawValue)
                .font(.headline).privacySensitive()
            Text(status).font(.subheadline.weight(.medium))
                .foregroundStyle(record.stage == .confirmed && record.final ? Color.green : WalletTheme.ink)
            Text(Date(timeIntervalSince1970: TimeInterval(record.submittedAt)).formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(WalletTheme.secondary)
            if record.stage == .reverted { Text("Сеть могла списать комиссию в ETH.").font(.caption) }
            if !record.final {
                Text("Не повторяйте перевод, пока результат не подтверждён.").font(.caption)
                Button {
                    Task { await transfers.refresh(walletID: record.walletID) }
                } label: {
                    Label(LocalizedStringKey(transfers.refreshing ? "Проверяем статус…" : "Обновить статус"), systemImage: "arrow.clockwise")
                        .frame(minHeight: 44)
                }.buttonStyle(.plain)
                 .disabled(transfers.refreshing || transfers.busy || !access.unlocked || access.activeWalletID != record.walletID || scenePhase != .active)
            }
            DisclosureGroup("Детали Ethereum Mainnet") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Получатель").font(.caption)
                    Text(record.intent.recipient).font(.caption.monospaced()).textSelection(.enabled)
                    Text("Хеш транзакции").font(.caption)
                    Text(record.txHash).font(.caption.monospaced()).textSelection(.enabled)
                    if let url = URL(string: "https://etherscan.io/tx/" + record.txHash) {
                        Link("Открыть в Etherscan", destination: url).frame(minHeight: 44)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
