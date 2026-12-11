import SwiftUI
import Charts

struct RootValidatorSelection: Identifiable { let id: Int }

/// Shared presentation of current verified snapshot. Never substitutes zero for missing data.
private struct RootNodeReading {
    let index: Int
    let status: RootStatus?
    let sample: RootNodeSample?
    var process: RootValidator? { status?.validators.first { $0.id == index } }
    var node: RootConsensus.Node? { status?.consensus?.nodes.first { $0.id == index } }
    var state: String {
        guard let process else { return "Нет данных" }
        guard process.running else { return "Остановлен" }
        switch node?.state {
        case "responding": return "RPC доступен"
        case "mismatch": return "Расхождение"
        default: return "RPC не подтверждён"
        }
    }
    var stateColor: Color {
        guard process?.running == true else { return .secondary }
        switch node?.state { case "responding": return .green; case "mismatch": return .red; default: return .orange }
    }
    var cpu: String { sample?.cpu.map { String(format: "%.1f%%", $0) } ?? "—" }
    var ram: String { sample?.rss.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .memory) } ?? "—" }
    var rpc: String { sample?.rpc.map { "\($0) мс" } ?? "—" }
    var height: String { node?.height.map(String.init) ?? "—" }
    var publicKey: String? {
        guard let keys = status?.manifest?.validator_keys, keys.indices.contains(index) else { return nil }
        return keys[index]
    }
}

struct RootNodeSummary: View {
    @EnvironmentObject private var root: RootStore
    let index: Int
    private var reading: RootNodeReading {
        let authorized = root.unlocked && root.connected && root.rootAuthority == .verified
        return .init(index: index, status: authorized ? root.status : nil, sample: authorized ? root.nodeHistory.byNode[index]?.last : nil)
    }
    var body: some View {
        RootPanel {
            HStack(spacing: 10) {
                Image(systemName: "server.rack").font(.title2).foregroundStyle(RootDesign.accent)
                    .frame(width: 43, height: 43).background(RootDesign.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Валидатор \(index + 1)").font(.headline)
                    Text("Spyder Devnet").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            RootStatusPill(text: reading.state, color: reading.stateColor)
            VStack(alignment: .leading, spacing: 4) {
                Text("Высота блока").font(.caption).foregroundStyle(.secondary)
                Text(reading.height).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
            }
            Divider()
            HStack(alignment: .top, spacing: 10) {
                metric("CPU", reading.cpu)
                metric("RAM", reading.ram)
                metric("RPC", reading.rpc)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: RootDesign.radius))
        .accessibilityHint("Открыть подробности валидатора")
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RootNodeDetail: View {
    @EnvironmentObject private var root: RootStore
    @Environment(\.dismiss) private var dismiss
    @State private var metric: RootNodeHistory.Metric = .cpu
    let index: Int
    private var authorized: Bool { root.unlocked && root.connected && root.rootAuthority == .verified }
    private var samples: [RootNodeSample] { authorized ? root.nodeHistory.byNode[index] ?? [] : [] }
    private var reading: RootNodeReading { .init(index: index, status: authorized ? root.status : nil, sample: samples.last) }
    var body: some View {
        NavigationStack {
            RootPage {
                RootNodeSummary(index: index)
                RootPanel("История ресурсов") {
                    Picker("Показатель", selection: $metric) {
                        Text("CPU").tag(RootNodeHistory.Metric.cpu)
                        Text("RAM").tag(RootNodeHistory.Metric.ram)
                        Text("RPC").tag(RootNodeHistory.Metric.rpc)
                    }.pickerStyle(.segmented)
                    RootNodeMetricChart(samples: samples, metric: metric)
                    Text("Локальные наблюдения · до 120 ответов / 30 минут. Пропуски и смена PID разрывают линии. Данные ps могут повторяться между ответами.").font(.caption).foregroundStyle(.secondary)
                }
                RootPanel("Процесс и консенсус") {
                    LabeledContent("Процесс", value: reading.process.map { $0.running ? "Запущен" : "Остановлен" } ?? "—")
                    LabeledContent("PID", value: reading.process?.pid.map(String.init) ?? "—")
                    LabeledContent("Код завершения", value: reading.process?.exit_code.map(String.init) ?? "—")
                    LabeledContent("Высота", value: reading.height)
                    LabeledContent("Общий блок", value: authorized && root.status?.consensus?.agreed == true ? root.status?.consensus?.common_height.map(String.init) ?? "—" : "—")
                    if let key = reading.publicKey { RootTechnicalText(label: "Публичный ключ валидатора", value: key) }
                    if authorized, let manifest = root.status?.manifest {
                        RootTechnicalText(label: "Chain ID", value: manifest.chain_id)
                        RootTechnicalText(label: "Genesis hash", value: manifest.genesis_hash)
                    }
                }
                RootPanel("RPC диагностика") {
                    LabeledContent("Status RPC", value: reading.node?.status_rpc?.label ?? "—")
                    LabeledContent("Block RPC", value: reading.node?.block_rpc?.label ?? "—")
                    if authorized, let updated = root.lastRefresh { LabeledContent("Получен ответ", value: updated.formatted(.dateTime.hour().minute().second())) }
                    Text("Запущенный процесс не доказывает финализацию блока. RPC показывает задержку ответа, а не пропускную способность сети.").font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Валидатор \(index + 1)")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button { Task { await root.refresh() } } label: { Image(systemName: "arrow.clockwise") }.disabled(!authorized || root.busy || root.refreshing).accessibilityLabel("Обновить") }
                }
        }
        #if os(macOS)
        .frame(minWidth: 500, idealWidth: 620, minHeight: 580)
        #endif
    }
}

private struct RootNodeMetricChart: View {
    let samples: [RootNodeSample]
    let metric: RootNodeHistory.Metric
    private var points: [RootNodeHistory.Point] { RootNodeHistory.points(samples, metric: metric) }
    private var unit: String { switch metric { case .cpu: return "%"; case .ram: return "MiB"; case .rpc: return "мс" } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let values = points
            let latest = values.last?.date == samples.last?.date ? values.last : nil
            Text(latest.map { String(format: "%.1f", $0.value) + " " + unit } ?? "—").font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
            if values.isEmpty {
                Label("Нет подтверждённых измерений", systemImage: "chart.xyaxis.line").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 140)
            } else {
                Chart(values) { point in
                    LineMark(x: .value("Время", point.date), y: .value(unit, point.value), series: .value("Интервал", point.segment)).foregroundStyle(RootDesign.accent)
                    PointMark(x: .value("Время", point.date), y: .value(unit, point.value)).foregroundStyle(RootDesign.accent).symbolSize(16)
                }.chartYScale(domain: .automatic(includesZero: true))
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel(format: .dateTime.hour().minute()); AxisGridLine() } }
                    .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                    .frame(height: 150).accessibilityLabel("История \(metric.rawValue) · \(unit)")
                if latest == nil { Text("Последний ответ не содержит этого показателя.").font(.caption).foregroundStyle(.secondary) }
                HStack {
                    statistic("Мин.", values.map(\.value).min())
                    statistic("Макс.", values.map(\.value).max())
                    statistic("Измерений", Double(values.count), count: true)
                }
            }
        }
    }
    private func statistic(_ title: String, _ value: Double?, count: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.map { String(format: count ? "%.0f" : "%.1f", $0) } ?? "—").font(.subheadline.weight(.semibold)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
