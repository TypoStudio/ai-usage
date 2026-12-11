import AIUsageCore
import Charts
import SwiftUI

/// 이번 기간의 사용률 그래프: 실제(실선), 적정(회색), 지금 속도로 계속 쓸 때(점선)
struct LimitChart: View {
    var usage: AccountUsage
    var limit: Limit
    var samples: [UsageSample]
    @State private var hovered: Date?

    /// 차트 안에서 `.secondary` 는 강조색을 흐리게 한 색이 된다 → 회색을 직접 지정한다
    private static let gray = Color.gray.opacity(0.8)

    private enum Line: String { case unrecorded, actual, expected, projected }

    var body: some View {
        if let start = limit.windowStart, let reset = limit.resetsAt, reset > Date(), let now = usage.fetchedAt, now > start {
            let recorded = points(now: now)
            let end = projectedEnd(reset: reset)
            let color = LimitBar.color(limit)
            VStack(alignment: .leading, spacing: 10) {
                readout(start: start, now: now, recorded: recorded, end: end)
                Chart {
                    line(.expected, [.init(date: start, percent: 0), .init(date: reset, percent: 100)], Self.gray, StrokeStyle(lineWidth: 1.5))
                    // 앱이 기록하기 전 구간은 값을 모르므로 흐린 선으로만 잇는다
                    if let first = recorded.first {
                        line(.unrecorded, [.init(date: start, percent: 0), first], color.opacity(0.35), StrokeStyle(lineWidth: 2))
                    }
                    line(.actual, recorded, color, StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    if let last = recorded.last, let end {
                        line(.projected, [last, end], color, StrokeStyle(lineWidth: 2, dash: [4, 4]))
                        PointMark(x: .value("시각", end.date), y: .value("사용률", end.percent))
                            .symbolSize(40).foregroundStyle(end.date < reset ? .orange : color)
                    }
                    if let last = recorded.last {
                        PointMark(x: .value("시각", last.date), y: .value("사용률", last.percent)).symbolSize(70).foregroundStyle(color)
                    }
                    if let hovered {
                        RuleMark(x: .value("시각", hovered)).lineStyle(StrokeStyle(lineWidth: 1)).foregroundStyle(Self.gray)
                    }
                }
                .chartLegend(.hidden)
                .chartXScale(domain: start...reset)
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 50, 100]) { v in
                        AxisGridLine().foregroundStyle(Color.gray.opacity(0.25))
                        AxisValueLabel { if let p = v.as(Double.self) { Text(verbatim: UsageFormat.percent(p)) } }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Color.gray.opacity(0.15))
                        if (limit.window ?? 0) > 86400 {
                            AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                        } else {
                            AxisValueLabel(format: .dateTime.hour().minute())
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { g in
                        Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                            guard case let .active(p) = phase, let frame = proxy.plotFrame.map({ g[$0] }), frame.contains(p) else { hovered = nil; return }
                            hovered = proxy.value(atX: p.x - frame.minX, as: Date.self)
                        }
                    }
                }
                .frame(height: 150)
                legend(color)
                if let first = recorded.first, first.date.timeIntervalSince(start) > (limit.window ?? 0) * 0.03 {
                    Text("흐린 선은 앱이 기록하기 전 구간이라 시작점과 바로 이은 것입니다.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// 기록 + 마지막 조회값
    private func points(now: Date) -> [UsageSample] {
        samples.filter { $0.date < now } + [UsageSample(date: now, percent: min(100, limit.percent))]
    }

    /// 예상선의 끝: 100% 에 먼저 닿으면 그 시각, 아니면 리셋 시각
    private func projectedEnd(reset: Date) -> UsageSample? {
        switch usage.fetchedAt.flatMap({ limit.forecast(measuredAt: $0) }) {
        case let .runsOut(d)?: return UsageSample(date: d, percent: 100)
        case let .lasts(p)?: return UsageSample(date: reset, percent: p)
        default: return nil
        }
    }

    private func line(_ kind: Line, _ data: [UsageSample], _ style: some ShapeStyle, _ stroke: StrokeStyle) -> some ChartContent {
        ForEach(data, id: \.date) { s in
            LineMark(x: .value("시각", s.date), y: .value("사용률", s.percent), series: .value("선", kind.rawValue))
                .foregroundStyle(style).lineStyle(stroke)
        }
    }

    /// 그래프 위에 마우스를 올린 시각의 값. 자리를 고정해 올리고 내릴 때 그래프가 움직이지 않는다.
    private func readout(start: Date, now: Date, recorded: [UsageSample], end: UsageSample?) -> some View {
        HStack(spacing: 10) {
            if let t = hovered, let reset = limit.resetsAt {
                let path = t <= now ? [UsageSample(date: start, percent: 0)] + recorded : [recorded.last, end].compactMap { $0 }
                Text(verbatim: t.formatted(.dateTime.month().day().hour().minute()))
                if let p = Self.value(path, at: t) {
                    t <= now ? Text("실제 \(UsageFormat.percent(p))") : Text("예상 \(UsageFormat.percent(p))")
                }
                Text("적정 \(UsageFormat.percent(t.timeIntervalSince(start) / reset.timeIntervalSince(start) * 100))")
            } else {
                Text("이번 기간 사용률")
            }
        }
        .font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
    }

    static func value(_ path: [UsageSample], at t: Date) -> Double? {
        for (a, b) in zip(path, path.dropFirst()) where a.date <= t && t <= b.date {
            let span = b.date.timeIntervalSince(a.date)
            return span <= 0 ? b.percent : a.percent + (b.percent - a.percent) * t.timeIntervalSince(a.date) / span
        }
        return nil
    }

    private func legend(_ color: Color) -> some View {
        HStack(spacing: 14) {
            item("실제", color, dash: [])
            item("이 속도면", color, dash: [4, 3])
            item("적정", Self.gray, dash: [])
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func item(_ title: LocalizedStringKey, _ color: Color, dash: [CGFloat]) -> some View {
        HStack(spacing: 5) {
            Path { $0.move(to: CGPoint(x: 0, y: 4)); $0.addLine(to: CGPoint(x: 18, y: 4)) }
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash)).frame(width: 18, height: 8)
            Text(title)
        }
    }
}
