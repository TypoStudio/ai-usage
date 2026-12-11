import AIUsageCore
import AIUsageFetch
import AppKit
import SwiftUI

struct DetailView: View {
    @EnvironmentObject private var model: UsageModel
    @EnvironmentObject private var focus: DetailFocus
    @AppStorage(Prefs.threshold) private var threshold = 90.0
    @State private var rawSheet: RawSheet?
    @State private var loginTarget: AccountConfig?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(model.providerOrder) { p in
                            section(p).id(p)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: focus.provider) { _, p in
                    if let p { withAnimation { proxy.scrollTo(p, anchor: .top) } }
                }
                .onAppear { if let p = focus.provider { proxy.scrollTo(p, anchor: .top) } }
            }
            Divider()
            footer
        }
        .frame(minWidth: 660, minHeight: 360)
        .sheet(item: $rawSheet) { s in RawResponseView(sheet: s) }
        .sheet(item: $loginTarget) { c in ClaudeLoginSheet(config: c) }
    }

    @ViewBuilder
    private func section(_ p: ProviderKind) -> some View {
        let configs = model.enabledAccounts.filter { $0.provider == p }
        VStack(alignment: .leading, spacing: 8) {
            Text(p.title).font(.headline)
            if configs.isEmpty {
                Text("켜진 계정이 없습니다. 설정에서 계정을 켜세요.").foregroundStyle(.secondary).font(.callout)
            }
            ForEach(configs) { c in
                AccountCard(usage: model.usage(for: c), threshold: threshold, login: p == .claude ? { loginTarget = c } : nil)
                    .contextMenu {
                        if p == .claude { Button("앱에서 로그인…") { loginTarget = c } }
                        Button("터미널 명령 복사") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(AccountCommand.command(for: model.usage(for: c)), forType: .string)
                        }
                        Button("응답 보기") {
                            rawSheet = RawSheet(id: c.id, title: c.label, text: model.rawResponses[c.id] ?? String(localized: "아직 받은 응답이 없습니다."))
                        }
                        Divider()
                        Button("이 계정 숨기기") { model.hide(c.id) }
                    }
            }
        }
    }

    private var footer: some View {
        HStack {
            if let e = model.snapshotError {
                Label("스냅샷 저장 실패: \(e)", systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.caption)
            } else if let d = model.lastUpdated {
                Text("마지막 갱신 \(d.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary).font(.callout)
            }
            Spacer()
            if model.isRefreshing { ProgressView().controlSize(.small) }
            Button("새로고침") { model.refresh() }.disabled(model.isRefreshing)
            SettingsLink { Text("설정…") }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

struct AccountCard: View {
    var usage: AccountUsage
    var threshold: Double
    /// Claude 계정: 앱 자체 OAuth 로그인 시트를 연다
    var login: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            RingGaugeView(account: usage, warnThreshold: threshold)
                .frame(width: 64, height: 64)
                .padding(6)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(usage.label).font(.system(.body, design: .monospaced).weight(.semibold))
                    Text(usage.email ?? "").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let plan = usage.plan { Text(plan).font(.caption).padding(.horizontal, 6).padding(.vertical, 1).background(.quaternary, in: Capsule()) }
                }
                statusLine
                // 만료·오류 상태의 한도 값은 지난 값이라 헷갈리므로 숨긴다
                if usage.status == .ok || usage.status == .refreshing {
                    ForEach(usage.limits, id: \.name) { l in limitRow(l) }
                }
            }
        }
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var statusLine: some View {
        switch usage.status {
        case .refreshing:
            Label("갱신 중…", systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.secondary)
        case .expired:
            VStack(alignment: .leading, spacing: 4) {
                Label(usage.error ?? String(localized: "토큰 만료"), systemImage: "key.slash").font(.caption).foregroundStyle(.orange)
                HStack {
                    if let login { Button("로그인…", action: login).controlSize(.mini) }
                    // .textSelection 을 붙이면 macOS 27 에서 글자가 위아래로 뒤집혀 그려진다 → 복사 버튼만 둔다
                    Text(AccountCommand.command(for: usage)).font(.caption.monospaced())
                    Button("복사") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(AccountCommand.command(for: usage), forType: .string)
                    }.controlSize(.mini)
                    Button("실행") { AccountCommand.runInTerminal(for: usage) }.controlSize(.mini)
                }
            }
        case .error:
            Label(usage.error ?? "", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red).lineLimit(2)
        case .ok:
            if let e = usage.error { Label(e, systemImage: "clock.badge.exclamationmark").font(.caption).foregroundStyle(.orange) }
        }
        if let w = usage.warning {
            Label(w, systemImage: "exclamationmark.octagon.fill").font(.caption).foregroundStyle(.red)
        }
    }

    /// 예상 열의 도움말: 리셋 전에 다 쓸 것 같으면 그 시각도 알려 준다
    private func forecastHelp(_ l: Limit) -> String {
        guard let fetchedAt = usage.fetchedAt, l.projectedPercent(measuredAt: fetchedAt) != nil else {
            return String(localized: "아직 리셋 때 사용률을 예상할 수 없습니다")
        }
        let base = String(localized: "지금 속도로 계속 쓸 때 리셋 시점의 예상 사용률")
        guard case let .runsOut(date)? = l.forecast(measuredAt: fetchedAt) else { return base }
        return base + "\n" + String(localized: "이 속도면 \(date.formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute())) 소진 (\(UsageFormat.remaining(until: date)) 남음)")
    }

    private func valueColumn(_ text: String, width: CGFloat, color: Color = .secondary, help: String) -> some View {
        Text(verbatim: text).font(.caption.monospacedDigit()).foregroundStyle(color).lineLimit(1)
            .frame(width: width, alignment: .trailing)
            .contentShape(Rectangle())
            .help(help)
    }

    private func limitRow(_ l: Limit) -> some View {
        let color = l.ring.map { RingGaugeView.colors[$0.rawValue] } ?? .gray
        let flagged = l.percent >= threshold || l.severity != nil
        return HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(l.name).font(.caption.monospaced()).frame(width: 84, alignment: .leading)
            // ProgressView 는 비활성 창에서 회색이 된다 → 직접 그린다
            GeometryReader { g in
                // 세 겹: 배경 → 적정 사용량 → 실사용량 (링과 같은 규칙)
                let expected = l.expectedPercent()
                let width = { (p: Double) in max(4, g.size.width * min(p, 100) / 100) }
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.18))
                    if let expected, expected > l.percent {
                        Capsule().fill(color.opacity(RingGaugeView.expectedOpacity)).frame(width: width(expected))
                    }
                    Capsule().fill(flagged ? RingGaugeView.alert : color).frame(width: width(l.percent))
                    if let expected, expected <= l.percent {
                        Capsule().fill(.black.opacity(RingGaugeView.overlapOpacity)).frame(width: width(expected))
                    }
                }
            }
            .frame(height: 6)
            valueColumn(UsageFormat.percent(l.percent), width: 36, color: flagged ? RingGaugeView.alert : .primary,
                        help: String(localized: "현재 사용률"))
            valueColumn(l.expectedPercent().map(UsageFormat.percent) ?? "-", width: 36,
                        help: String(localized: "적정 사용률: 리셋까지 고르게 쓸 때 지금 있어야 할 위치"))
            valueColumn(UsageFormat.remaining(until: l.resetsAt), width: 54, help: String(localized: "리셋까지 남은 시간"))
            // 100% 를 넘으면 리셋 전에 다 쓴다
            let projected = usage.fetchedAt.flatMap { l.projectedPercent(measuredAt: $0) }
            valueColumn(projected.map(UsageFormat.percent) ?? "-", width: 40, color: (projected ?? 0) > 100 ? .orange : .secondary,
                        help: forecastHelp(l))
            // 정확한 리셋 일시 (시스템 언어·시간대 형식, 예: 9월 24일 (목) 오전 9:00)
            Text(l.resetsAt.map { $0.formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute()) } ?? "-")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 130, alignment: .trailing)
                .help(l.resetsAt.map { String(localized: "리셋 시각: \($0.formatted(date: .complete, time: .standard))") } ?? "")
        }
    }
}

struct RawSheet: Identifiable {
    var id: String
    var title: String
    var text: String
}

struct RawResponseView: View {
    var sheet: RawSheet
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading) {
            Text(sheet.title).font(.headline)
            ScrollView {
                Text(sheet.text).font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sheet.text, forType: .string)
                }
                Button("닫기") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 520, height: 480)
    }
}

/// 브라우저에서 로그인 → 표시된 코드를 붙여 넣기 → 앱 전용 토큰 저장. 이후 갱신은 이 토큰으로만 한다.
struct ClaudeLoginSheet: View {
    var config: AccountConfig
    @EnvironmentObject private var model: UsageModel
    @Environment(\.dismiss) private var dismiss
    @State private var login = ClaudeOAuth.beginLogin()
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(config.label) 로그인").font(.headline)
            Text("브라우저에서 이 계정(\(ClaudeFetcher.email(dir: config.id) ?? config.id))으로 로그인하면 코드가 표시됩니다. 그 코드를 아래에 붙여 넣으세요. 한 번 로그인하면 앱이 스스로 토큰을 갱신합니다.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("브라우저 열기") { NSWorkspace.shared.open(login.url) }
            TextField("코드 붙여넣기", text: $code).textFieldStyle(.roundedBorder).onSubmit(submit)
            if let error { Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("취소") { dismiss() }
                Button("확인", action: submit).keyboardShortcut(.defaultAction).disabled(code.isEmpty || busy)
            }
        }
        .padding()
        .frame(width: 440)
    }

    private func submit() {
        guard !code.isEmpty, !busy else { return }
        busy = true
        error = nil
        Task {
            do {
                _ = try await ClaudeOAuth.finishLogin(login, pasted: code, dir: config.id)
                dismiss()
                model.refresh()
            } catch {
                self.error = "\(error)"
            }
            busy = false
        }
    }
}
