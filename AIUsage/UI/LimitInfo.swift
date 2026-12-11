import AIUsageCore
import SwiftUI

/// 세 겹 막대: 배경 → 적정 사용량 → 실사용량 (링과 같은 규칙). ProgressView 는 비활성 창에서 회색이 된다 → 직접 그린다
struct LimitBar: View {
    var limit: Limit
    var flagged: Bool

    static func color(_ l: Limit) -> Color { l.ring.map { RingGaugeView.colors[$0.rawValue] } ?? .gray }

    var body: some View {
        let color = Self.color(limit)
        let expected = limit.expectedPercent()
        GeometryReader { g in
            let width = { (p: Double) in max(4, g.size.width * min(p, 100) / 100) }
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.18))
                if let expected, expected > limit.percent {
                    Capsule().fill(color.opacity(RingGaugeView.expectedOpacity)).frame(width: width(expected))
                }
                Capsule().fill(flagged ? RingGaugeView.alert : color).frame(width: width(limit.percent))
                if let expected, expected <= limit.percent {
                    Capsule().fill(.black.opacity(RingGaugeView.overlapOpacity)).frame(width: width(expected))
                }
            }
        }
    }
}

/// 한도 줄 끝의 (i) — 누르면 값과 설명을 크게 보여 준다
struct LimitInfoButton: View {
    var usage: AccountUsage
    var limit: Limit
    var flagged: Bool
    var samples: [UsageSample]
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").font(.callout).foregroundStyle(.secondary).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("자세히 보기"))
        .popover(isPresented: $shown, arrowEdge: .trailing) { LimitInfoPanel(usage: usage, limit: limit, flagged: flagged, samples: samples) }
    }
}

struct LimitInfoPanel: View {
    var usage: AccountUsage
    var limit: Limit
    var flagged: Bool
    var samples: [UsageSample]

    var body: some View {
        let expected = limit.expectedPercent()
        let projected = usage.fetchedAt.flatMap { limit.projectedPercent(measuredAt: $0) }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle().fill(LimitBar.color(limit)).frame(width: 10, height: 10)
                Text(verbatim: "\(usage.label) · \(limit.name)").font(.title3.weight(.semibold))
            }
            if let expected { summary(expected) }
            LimitBar(limit: limit, flagged: flagged).frame(height: 12)
            HourlyUsageView(usage: usage, limit: limit, samples: samples)
            Divider()
            row("현재 사용률", UsageFormat.percent(limit.percent), color: flagged ? RingGaugeView.alert : .primary,
                note: limit.percent > (expected ?? 100) ? "막대의 채워진 부분 전체입니다. 밝은 쪽이 적정을 넘은 양입니다."
                    : "막대의 진한 부분입니다. 그 뒤의 중간 톤이 적정 사용량입니다.")
            row("적정 사용률", expected.map(UsageFormat.percent) ?? "-",
                note: "리셋까지 고르게 쓸 때 지금 있어야 할 위치입니다.")
            row("리셋 때 예상 사용률", projected.map(UsageFormat.percent) ?? "-", color: (projected ?? 0) > 100 ? .orange : .primary,
                note: "이번 기간의 평균 속도로 계속 쓸 때입니다. 100%를 넘으면 리셋 전에 다 씁니다.")
            row("예상 소진 시각", runOut.text, color: runOut.color, note: runOut.note)
            row("리셋 시각", limit.resetsAt.map(Self.format) ?? "-",
                note: limit.resetsAt.map { "\(UsageFormat.remaining(until: $0)) 남음" })
        }
        .padding(20)
        .frame(width: 440)
    }

    private static func format(_ d: Date) -> String {
        d.formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute())
    }

    private var runOut: (text: String, color: Color, note: LocalizedStringKey?) {
        switch usage.fetchedAt.flatMap({ limit.forecast(measuredAt: $0) }) {
        case .exhausted?: return (String(localized: "이미 다 씀"), RingGaugeView.alert, nil)
        case let .runsOut(d)?: return (Self.format(d), .orange, "\(UsageFormat.remaining(until: d)) 남음")
        case .lasts?: return (String(localized: "리셋까지 남음"), .primary, nil)
        case nil: return ("-", .secondary, "기간이 막 시작됐거나 정보가 부족해 아직 예상할 수 없습니다.")
        }
    }

    @ViewBuilder
    private func summary(_ expected: Double) -> some View {
        let diff = Int(limit.percent.rounded()) - Int(expected.rounded())
        Group {
            if diff > 0 {
                Text("적정보다 \(diff)%p 더 썼습니다").foregroundStyle(.orange)
            } else if diff < 0 {
                Text("적정보다 \(-diff)%p 덜 썼습니다").foregroundStyle(.secondary)
            } else {
                Text("적정 속도로 쓰고 있습니다").foregroundStyle(.secondary)
            }
        }
        .font(.body)
    }

    private func row(_ title: LocalizedStringKey, _ value: String, color: Color = .primary, note: LocalizedStringKey?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.body)
                Spacer()
                Text(verbatim: value).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(color)
            }
            if let note { Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}
