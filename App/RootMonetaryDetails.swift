import SwiftUI
import Charts

enum RootEconomySection: String, CaseIterable, Identifiable {
    case economy = "Экономика", treasury = "Казначейство"
    var id: String { rawValue }
}

struct RootMonetaryDetails: View {
    @State private var year = 1
    @State private var selectedRole = "community"
    private let policy = RootDashboardPolicy.self
    private var allocations: [RootDashboardPolicy.Allocation] {
        policy.allocations.sorted { a, b in a.percent == b.percent ? a.id < b.id : a.percent > b.percent }
    }
    private var selection: RootDashboardPolicy.Allocation { allocations.first { $0.id == selectedRole } ?? allocations[0] }
    private var reward: UInt64 { policy.rewards[year - 1] }
    private var cumulative: UInt64 { policy.rewards.prefix(year).reduce(0, +) }
    private func name(_ role: String) -> String {
        switch role {
        case "community": return "Сообщество"
        case "validators": return "Валидаторы"
        case "treasury": return "Treasury"
        case "team": return "Команда"
        case "founder": return "Основатель"
        case "partners": return "Партнёры"
        case "security": return "Безопасность"
        default: return role
        }
    }
    private func color(_ role: String) -> Color {
        switch role {
        case "community": return RootDesign.brandRed
        case "validators": return Color(red: 0.95, green: 0.42, blue: 0.4)
        case "treasury": return Color(red: 0.65, green: 0.13, blue: 0.13)
        case "team": return Color(red: 0.95, green: 0.67, blue: 0.65)
        case "founder": return Color(red: 0.4, green: 0.09, blue: 0.09)
        case "partners": return Color(red: 0.65, green: 0.65, blue: 0.68)
        default: return Color(red: 0.43, green: 0.43, blue: 0.46)
        }
    }
    var body: some View {
        RootPanel("Распределение · M-01") {
            Chart(allocations) { allocation in
                SectorMark(angle: .value("Доля", allocation.percent), innerRadius: .ratio(0.65), angularInset: 2)
                    .foregroundStyle(color(allocation.id).opacity(selectedRole == allocation.id ? 1 : 0.55))
            }
            .chartLegend(.hidden)
            .chartBackground { proxy in
                GeometryReader { geo in
                    if let plot = proxy.plotFrame {
                        let frame = geo[plot]
                        VStack(spacing: 4) {
                            Text("\(selection.percent)%").font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
                            Text(name(selection.id)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
                        }.position(x: frame.midX, y: frame.midY)
                    }
                }
            }
            .frame(height: 216)
            .accessibilityLabel("Распределение максимального предложения SPD")
            Text(policy.format(selection.atomic) + " SPD").font(.title3.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.6)
            ForEach(allocations) { allocation in
                Button { selectedRole = allocation.id } label: {
                    HStack(spacing: 10) {
                        Circle().fill(color(allocation.id)).frame(width: 11, height: 11)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(name(allocation.id)).font(.subheadline.weight(.semibold))
                            Text(policy.format(allocation.atomic) + " SPD").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer(minLength: 4)
                        Text("\(allocation.percent)%").font(.headline.monospacedDigit()).foregroundStyle(RootDesign.accent)
                        if selectedRole == allocation.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(RootDesign.accent) }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selectedRole == allocation.id ? .isSelected : [])
            }
        }
        RootPanel("Эмиссия и предложение") {
            exactRow("Genesis · 75%", policy.genesisAtomic)
            exactRow("Резерв наград · 25%", policy.reserveAtomic)
            exactRow("Максимум", policy.maxAtomic)
            LabeledContent("Фактическое предложение Mainnet", value: "—")
            LabeledContent("Обращающееся предложение Mainnet", value: "—")
            Text("Расчётные параметры утверждённой политики. Фактические данные Mainnet отсутствуют; Devnet не является частью этой эмиссии.").font(.caption).foregroundStyle(.secondary)
        }
        RootPanel("Награды валидаторов") {
            Text("Год \(year) из 15").font(.subheadline.weight(.semibold)).foregroundStyle(RootDesign.accent)
            Text(policy.format(reward)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit().minimumScaleFactor(0.55)
            Text("SPD · годовой бюджет").font(.caption).foregroundStyle(.secondary)
            Chart(Array(policy.rewards.enumerated()), id: \.offset) { entry in
                BarMark(x: .value("Год", entry.offset + 1), y: .value("Млн SPD", Double(entry.element) / 1e15))
                    .foregroundStyle(RootDesign.accent.opacity(entry.offset + 1 == year ? 1 : 0.28))
                    .cornerRadius(4)
            }
            .chartXAxis { AxisMarks(values: [1, 5, 10, 15]) }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 170)
            .accessibilityLabel("Годовые бюджеты наград в миллионах SPD")
            Slider(value: Binding(get: { Double(year) }, set: { year = min(15, max(1, Int($0.rounded()))) }), in: 1...15, step: 1)
                .tint(RootDesign.accent).accessibilityLabel("Год наград").accessibilityValue("\(year)")
            HStack { Text("1 год"); Spacer(); Text("15 лет") }.font(.caption).foregroundStyle(.secondary)
            exactRow("Накопленный бюджет", cumulative)
            exactRow("Оставшийся резерв", policy.reserveAtomic - cumulative)
            exactRow("Расчётное предложение после года", policy.genesisAtomic + cumulative)
            Text("−10% в год. График округлён только визуально; значения выше точны до 9 знаков. Не является начислением в работающей сети.").font(.caption).foregroundStyle(.secondary)
        }
        RootPanel("Вестинг") {
            ForEach(allocations.filter { $0.id != "validators" }) { allocation in
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text(name(allocation.id)).font(.subheadline.weight(.semibold)); Spacer(); Text("\(allocation.years) лет").font(.subheadline.monospacedDigit()) }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.07))
                            Capsule().fill(color(allocation.id).opacity(0.45)).frame(width: geo.size.width * CGFloat(allocation.years) / 12)
                            if let cliff = allocation.cliff { Capsule().fill(color(allocation.id)).frame(width: geo.size.width * CGFloat(cliff) / 12) }
                        }
                    }.frame(height: 8).accessibilityHidden(true)
                    Text(allocation.cliff.map { "Cliff: \($0) года" } ?? "Cliff не определён в M-01").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Длины полос — сроки политики, не фактические разблокировки. Даты старта, правила исполнения и подтверждённые балансы не подменяются прогнозом.").font(.caption).foregroundStyle(.secondary)
        }
        RootPanel("Комиссии и правила") {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Rectangle().fill(RootDesign.accent).frame(width: geo.size.width * CGFloat(policy.validatorFee) / 100)
                    Rectangle().fill(RootDesign.accent.opacity(0.3))
                }.clipShape(Capsule())
            }.frame(height: 10).accessibilityHidden(true)
            LabeledContent("Валидаторы", value: "\(policy.validatorFee)%")
            LabeledContent("Treasury", value: "\(policy.treasuryFee)%")
            LabeledContent("Сжигание", value: "\(policy.burnFee)%")
            LabeledContent("Точность", value: "9 знаков")
            Label("Произвольная эмиссия запрещена", systemImage: "lock.shield").foregroundStyle(RootDesign.accent).font(.subheadline.weight(.medium))
            Text("Это правила будущей основной сети, а не действующие комиссии Devnet.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func exactRow(_ label: String, _ value: UInt64) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(policy.format(value) + " SPD").font(.subheadline.weight(.semibold)).monospacedDigit().textSelection(.enabled)
        }
    }
}
