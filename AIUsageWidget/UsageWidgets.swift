import AIUsageCore
import SwiftUI
import WidgetKit

@main
struct AIUsageWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClaudeUsageWidget()
        CodexUsageWidget()
        AntigravityUsageWidget()
        AllAccountsUsageWidget()
    }
}

/// 모든 프로바이더의 계정을 한 위젯에. 계정 선택 없이 설정 순서(Claude → Codex → Antigravity)로 보여 준다.
struct AllAccountsUsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AllAccountsUsageWidget", provider: AllAccountsTimelineProvider()) { UsageWidgetView(entry: $0) }
            .configurationDisplayName("전체 계정 사용량")
            .description("Claude Code·Codex·Antigravity 계정을 한 위젯에. 계정마다 링 게이지 하나.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

struct ClaudeUsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ClaudeUsageWidget", intent: ClaudeAccountIntent.self,
                               provider: UsageTimelineProvider<ClaudeAccountIntent>()) { UsageWidgetView(entry: $0) }
            .configurationDisplayName("Claude Code 사용량")
            .description("계정마다 링 게이지 하나. 바깥 5시간, 가운데 주간, 안쪽 주간 Fable.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

struct CodexUsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "CodexUsageWidget", intent: CodexAccountIntent.self,
                               provider: UsageTimelineProvider<CodexAccountIntent>()) { UsageWidgetView(entry: $0) }
            .configurationDisplayName("Codex 사용량")
            .description("계정마다 링 게이지 하나. 바깥 5시간, 가운데 7일.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

struct AntigravityUsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "AntigravityUsageWidget", intent: AntigravityAccountIntent.self,
                               provider: UsageTimelineProvider<AntigravityAccountIntent>()) { UsageWidgetView(entry: $0) }
            .configurationDisplayName("Antigravity 사용량")
            .description("링 게이지 하나. 바깥 Gemini 5시간, 가운데 Gemini 주간, 안쪽 Claude·GPT 주간.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

struct UsageWidgetView: View {
    var entry: UsageEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .padding(14)
            .foregroundStyle(.white)
            .containerBackground(Color.black, for: .widget)
            .widgetURL(URL(string: entry.provider.map { "aiusage://open?provider=\($0.rawValue)" } ?? "aiusage://open"))
    }

    /// 통합 위젯은 프로바이더 셋을 한 번에 보여야 하므로 4개까지
    private var maxAccounts: Int { entry.provider == nil ? 4 : 3 }

    @ViewBuilder
    private var content: some View {
        if entry.accounts.isEmpty {
            VStack(spacing: 6) {
                header
                Spacer()
                Text("앱을 실행해 계정을 확인하세요").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Spacer()
            }
        } else {
            switch family {
            case .systemSmall: if entry.provider == nil { smallGrid } else { small }
            case .systemLarge: large
            default: medium
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(entry.provider?.title ?? String(localized: "AI 사용량")).font(.caption.weight(.semibold))
            Spacer(minLength: 4)
            if entry.isStale {
                Text("앱 실행 필요").font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RingGaugeView.alert, in: Capsule())
            } else {
                Text(entry.snapshot.updatedAt, style: .time).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var small: some View {
        let a = entry.selectedAccount
        return VStack(spacing: 6) {
            header
            RingGaugeView(account: a, warnThreshold: entry.snapshot.warnThreshold, now: entry.date)
            caption(a)
        }
    }

    /// 통합 위젯 small: 2×2 작은 게이지
    private var smallGrid: some View {
        let list = Array(entry.accounts.prefix(4))
        let rows = stride(from: 0, to: list.count, by: 2).map { Array(list[$0..<min($0 + 2, list.count)]) }
        return VStack(spacing: 4) {
            header
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 6) {
                    ForEach(rows[r]) { a in
                        VStack(spacing: 2) {
                            RingGaugeView(account: a, warnThreshold: entry.snapshot.warnThreshold, now: entry.date)
                            caption(a)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    /// 게이지 아래: 라벨 + 가장 높은 사용률
    private func caption(_ a: AccountUsage?) -> some View {
        HStack(spacing: 4) {
            Text(a?.label ?? "").foregroundStyle(.secondary)
            if let a, a.status == .ok {
                Text(UsageFormat.percent(a.maxPercent))
                    .foregroundStyle(a.maxPercent >= entry.snapshot.warnThreshold || a.warning != nil ? RingGaugeView.alert : .white)
            }
        }
        .font(.caption2.monospaced())
        .lineLimit(1)
    }

    private var medium: some View {
        VStack(spacing: 8) {
            header
            HStack(spacing: 10) {
                ForEach(Array(entry.accounts.prefix(maxAccounts))) { a in
                    VStack(spacing: 4) {
                        RingGaugeView(account: a, warnThreshold: entry.snapshot.warnThreshold, now: entry.date)
                        caption(a)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ForEach(Array(entry.accounts.prefix(maxAccounts))) { a in
                HStack(spacing: 12) {
                    let ring: CGFloat = entry.accounts.count > 3 ? 70 : 92
                    RingGaugeView(account: a, warnThreshold: entry.snapshot.warnThreshold, now: entry.date).frame(width: ring, height: ring)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(a.label).font(.caption.monospaced().weight(.semibold))
                            Text(a.email ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            // 리셋 전에 다 쓸 한도가 있으면 가장 먼저 닿는 것까지 남은 시간 (색 = 그 한도의 링)
                            if a.status == .ok, let r = a.soonestRunOut(among: a.limits.filter { $0.ring != nil }) {
                                Spacer(minLength: 4)
                                HStack(spacing: 2) {
                                    Image(systemName: "flame.fill")
                                    Text(UsageFormat.remaining(until: r.date, now: entry.date))
                                }
                                .font(.caption2.monospacedDigit()).foregroundStyle(RingGaugeView.colors[r.limit.ring!.rawValue]).fixedSize()
                            }
                        }
                        if a.status == .ok {
                            ForEach(a.limits.filter { $0.ring != nil }, id: \.name) { l in
                                HStack(spacing: 6) {
                                    Circle().fill(RingGaugeView.colors[l.ring!.rawValue]).frame(width: 6, height: 6)
                                    Text(l.name).font(.caption2.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                                    Text(UsageFormat.percent(l.percent)).font(.caption2.monospacedDigit())
                                    Text(UsageFormat.remaining(until: l.resetsAt, now: entry.date)).font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                                }
                            }
                            if let w = a.warning { Text(w).font(.caption2).foregroundStyle(RingGaugeView.alert).lineLimit(1) }
                        } else {
                            Text(a.error ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}
