import AIUsageCore
import AIUsageFetch
import Charts
import SwiftUI

/// 이번 기간의 시간별 사용률(%p)과 토큰 소비량. 토큰은 이 Mac 의 CLI 로그에서 읽는다.
struct HourlyUsageView: View {
    var usage: AccountUsage
    var limit: Limit
    var samples: [UsageSample]
    @State private var events: [TokenEvent] = []
    @State private var loading = true
    @State private var hasLogs = true

    var body: some View {
        HourlyCharts(limit: limit, buckets: HourlyUsage.buckets(limit: limit, samples: samples, events: events, now: usage.fetchedAt ?? Date()),
                     hasLogs: hasLogs, loading: loading)
            .task(id: usage.fetchedAt) {
                guard let start = limit.windowStart else { loading = false; return }
                // 처음에는 로그를 모두 훑느라 몇 초 걸릴 수 있다
                let found = await TokenLogReader.shared.events(provider: usage.provider, dir: usage.id, since: start)
                events = found ?? []
                hasLogs = found != nil
                loading = false
            }
    }
}

struct HourlyCharts: View {
    var limit: Limit
    var buckets: [UsageBucket]
    var hasLogs = true
    var loading = false
    @State private var hovered: Date?

    /// 차트 안에서 `.secondary` 는 강조색을 흐리게 한 색이 된다 → 회색을 직접 지정한다
    private static let grid = Color.gray.opacity(0.25)

    private var step: TimeInterval { HourlyUsage.step(window: limit.window ?? 0) }
    private var hoveredBucket: UsageBucket? { hovered.flatMap { t in buckets.first { $0.start <= t && t < $0.end } } }

    var body: some View {
        if let first = buckets.first, let last = buckets.last, loading || buckets.contains(where: { $0.percent > 0 || $0.tokens > 0 }) {
            let color = LimitBar.color(limit)
            // 기간 초반에 막대 한두 개가 화면을 다 채우지 않게 최소 폭을 둔다
            let domain = first.start...max(last.end, first.start.addingTimeInterval(step * 8))
            VStack(alignment: .leading, spacing: 10) {
                readout
                title(unitTitle(percent: true), "합계 \(Self.percent(buckets.reduce(0) { $0 + $1.percent }))")
                chart(domain, label: Self.percent) { b in
                    bar(b, from: 0, to: b.recorded, color)
                    bar(b, from: b.recorded, to: b.percent, color.opacity(0.45))
                }
                if hasLogs {
                    title(unitTitle(percent: false), "합계 \(UsageFormat.tokens(buckets.reduce(0) { $0 + $1.tokens }))")
                    chart(domain, label: { UsageFormat.tokens(Int($0)) }) { b in bar(b, from: 0, to: Double(b.tokens), color) }
                        .overlay { if loading { ProgressView().controlSize(.small) } }
                }
                notes
            }
        }
    }

    private static func percent(_ p: Double) -> String { String(format: p >= 10 || p == 0 ? "%.0f%%" : "%.1f%%", p) }

    private func unitTitle(percent: Bool) -> LocalizedStringKey {
        switch step {
        case ..<3600: return percent ? "30분별 사용률" : "30분별 토큰 소비량"
        case ..<86400: return percent ? "시간별 사용률" : "시간별 토큰 소비량"
        default: return percent ? "일별 사용률" : "일별 토큰 소비량"
        }
    }

    private func title(_ t: LocalizedStringKey, _ total: LocalizedStringKey) -> some View {
        HStack {
            Text(t)
            Spacer()
            Text(total).monospacedDigit()
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    private func bar(_ b: UsageBucket, from: Double, to: Double, _ color: Color) -> some ChartContent {
        // 이웃 막대와 틈을 둔다
        RectangleMark(xStart: .value("시작", b.start.addingTimeInterval(step * 0.1)), xEnd: .value("끝", b.end.addingTimeInterval(-step * 0.1)),
                      yStart: .value("아래", from), yEnd: .value("위", to))
            .foregroundStyle(color)
            .opacity(hoveredBucket == nil || hoveredBucket == b ? 1 : 0.4)
    }

    private func chart(_ domain: ClosedRange<Date>, label: @escaping (Double) -> String,
                       @ChartContentBuilder bars: @escaping (UsageBucket) -> some ChartContent) -> some View {
        Chart { ForEach(buckets, id: \.start) { bars($0) } }
            .chartXScale(domain: domain)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Self.grid)
                    // 두 차트의 가로축이 맞도록 눈금 글자 폭을 고정한다
                    AxisValueLabel { if let y = v.as(Double.self) { Text(verbatim: label(y)).frame(width: 44, alignment: .trailing) } }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine().foregroundStyle(Self.grid.opacity(0.5))
                    if domain.upperBound.timeIntervalSince(domain.lowerBound) > 1.5 * 86400 {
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
            .frame(height: 96)
    }

    /// 마우스를 올린 막대의 값. 자리를 고정해 올리고 내릴 때 그래프가 움직이지 않는다.
    private var readout: some View {
        HStack(spacing: 10) {
            if let b = hoveredBucket {
                if step < 86400 {
                    Text(verbatim: "\(b.start.formatted(.dateTime.month().day().hour().minute()))–\(b.end.formatted(.dateTime.hour().minute()))")
                } else {
                    Text(verbatim: b.start.formatted(.dateTime.month().day()))
                }
                b.estimated > 0 ? Text("사용률 약 \(Self.percent(b.percent))") : Text("사용률 \(Self.percent(b.percent))")
                if hasLogs { Text("토큰 \(UsageFormat.tokens(b.tokens)) (캐시 읽기 \(UsageFormat.tokens(b.cacheRead)))") }
            } else {
                Text("막대에 마우스를 올리면 값이 나옵니다")
            }
        }
        .font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 2) {
            if buckets.contains(where: { $0.estimated > 0 }) {
                Text("흐린 막대는 앱이 기록하기 전이라 토큰 비율로 나눈 추정치입니다.")
            }
            if hasLogs {
                Text("토큰은 이 Mac의 로그 기준이며 캐시 읽기는 뺐습니다. 다른 기기나 웹에서 쓴 양은 들어가지 않습니다.")
            }
        }
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
