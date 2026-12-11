import SwiftUI
import Charts

struct RootDashboardChart: View {
    enum Metric { case height, rpc }
    @Environment(\.colorScheme) private var scheme
    private var chartColor: Color { scheme == .dark ? Color(red: 1, green: 0.384, blue: 0.384) : Color(red: 0.851, green: 0.176, blue: 0.169) }
    let samples: [RootDashboardSample]
    let metric: Metric
    private struct Point: Identifiable {
        let date: Date
        let value: Double
        let segment: Int
        var id: Date { date }
    }
    private var points: [Point] {
        var result: [Point] = [], segment = 0
        var previous: Date?
        for sample in samples {
            let value = metric == .height ? sample.height.map { Double($0) } : sample.rpcMilliseconds
            guard let value else { segment += 1; previous = nil; continue }
            if let previous, sample.date.timeIntervalSince(previous) > 30 { segment += 1 }
            result.append(.init(date: sample.date, value: value, segment: segment))
            previous = sample.date
        }
        return result
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(metric == .height ? "Согласованная высота" : "Средняя задержка RPC · мс").font(.subheadline.weight(.semibold))
            if points.isEmpty {
                Label("Ожидаем подтверждённые измерения", systemImage: "chart.xyaxis.line")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
            } else {
                Chart(points) { point in
                    LineMark(x: .value("Время", point.date), y: .value("Значение", point.value), series: .value("Интервал", point.segment))
                        .foregroundStyle(chartColor)
                    PointMark(x: .value("Время", point.date), y: .value("Значение", point.value))
                        .foregroundStyle(chartColor).symbolSize(13)
                }
                .chartYScale(domain: .automatic(includesZero: metric == .rpc))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel(format: .dateTime.hour().minute()); AxisGridLine() } }
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .frame(height: 116)
                .accessibilityLabel(metric == .height ? "История согласованной высоты" : "История задержки RPC")
                if points.count == 1 { Text("Первое измерение · история появится после следующих ответов").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}
