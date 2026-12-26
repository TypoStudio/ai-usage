import AIUsageCore
import AIUsageFetch
import AppKit
import Foundation
import WidgetKit

/// 계정 목록·조회·스냅샷·위젯 리로드를 맡는다.
@MainActor
final class UsageModel: ObservableObject {
    static let shared = UsageModel()

    @Published var accounts: [AccountConfig] = []
    /// 상세 창·설정·스냅샷의 프로바이더 순서. 저장된 순서 뒤에 새로 생긴 프로바이더를 붙인다.
    @Published private(set) var providerOrder: [ProviderKind] = ProviderKind.allCases
    @Published private(set) var usages: [String: AccountUsage] = [:]
    @Published private(set) var rawResponses: [String: String] = [:]
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isRefreshing = false
    @Published var snapshotError: String?
    /// 이번 기간의 사용률 기록 (상세 패널 그래프). 앱만 읽고 쓴다.
    @Published private(set) var history = UsageHistory()
    private static let historyURL = URL.applicationSupportDirectory.appending(path: "AIUsage/history.json")

    private var timer: Timer?
    /// 429 백오프: 계정별 다음 허용 시각과 현재 지연
    private var backoff: [String: (until: Date, delay: TimeInterval)] = [:]
    /// 화면이 꺼져 있거나 잠자기 중이면 갱신하지 않는다. 다크웨이크(화면 꺼진 채 잠깐 깨는 것) 중에
    /// 토큰 갱신이 돌다가 잠자기로 끊기면 서버는 갱신 토큰을 교체했는데 우리는 저장을 못 해 로그인이 풀린다.
    private var screensAsleep = false
    private var lastWidgetReload = Date.distantPast
    private var lastWidgetPayload: Data?
    private var versions: AccountFetcher.Versions?
    private var authenticationSetupCount = 0
    private var refreshWaiters: [CheckedContinuation<Void, Never>] = []

    /// `--demo`: README 스크린샷용 가짜 계정. 조회·스냅샷 쓰기·알림을 모두 건너뛴다.
    let isDemo = CommandLine.arguments.contains("--demo")

    private init() {
        Prefs.registerDefaults()
        let saved = (UserDefaults.standard.stringArray(forKey: Prefs.providerOrder) ?? []).compactMap(ProviderKind.init(rawValue:))
        providerOrder = saved + ProviderKind.allCases.filter { !saved.contains($0) }
        if isDemo {
            (accounts, usages) = DemoData.make()
            history = DemoData.history(Array(usages.values))
            lastUpdated = Date()
            return
        }
        accounts = AccountStore.merge(AccountStore.load(), discovered: AccountDiscovery.discover())
        AccountStore.save(accounts)
        history = UsageHistory.load(from: Self.historyURL)
        // 이전 스냅샷으로 먼저 채워 둔다
        for u in SnapshotStore.load().accounts { usages[u.id] = u }
    }

    /// 켜진 계정을 프로바이더 순서대로 (같은 프로바이더 안에서는 설정 순서 유지)
    var enabledAccounts: [AccountConfig] {
        let rank = Dictionary(uniqueKeysWithValues: providerOrder.enumerated().map { ($1, $0) })
        return accounts.filter(\.enabled).enumerated()
            .sorted { (rank[$0.element.provider] ?? 9, $0.offset) < (rank[$1.element.provider] ?? 9, $1.offset) }
            .map(\.element)
    }

    /// 프로바이더 섹션을 위(-1)·아래(+1)로 한 칸 옮긴다
    func moveProvider(_ p: ProviderKind, by delta: Int) {
        guard let i = providerOrder.firstIndex(of: p), providerOrder.indices.contains(i + delta) else { return }
        providerOrder.swapAt(i, i + delta)
        UserDefaults.standard.set(providerOrder.map(\.rawValue), forKey: Prefs.providerOrder)
        if !isDemo { writeSnapshot(force: true) }
    }

    func usage(for config: AccountConfig) -> AccountUsage {
        var u = usages[config.id] ?? AccountUsage(id: config.id, provider: config.provider, label: config.label, status: .refreshing)
        u.label = config.label
        return u
    }

    // MARK: 계정 편집

    func updateAccounts(_ new: [AccountConfig]) {
        accounts = new
        if isDemo { return }
        AccountStore.save(new)
        writeSnapshot(force: true)
    }

    func rediscover() {
        let merged = AccountStore.merge(accounts, discovered: AccountDiscovery.discover())
        guard merged != accounts else { return }
        updateAccounts(merged)
        refresh()
    }

    func addManual(_ account: DiscoveredAccount) {
        let path = account.path, p = account.provider
        if !isDemo { AccountStore.removed.remove(path) }
        var updated = accounts
        if let i = updated.firstIndex(where: { $0.id == path }) {
            updated[i].enabled = true
        } else {
            updated.append(AccountConfig(id: path, provider: p,
                                         label: AccountDiscovery.defaultLabel(provider: p, path: path),
                                         enabled: true, manual: true))
        }
        updateAccounts(updated)
        refresh()
    }

    /// 새 환경은 로그인 전에도 목록에 남겨 두며, 프로바이더를 파일 내용에서 추측하지 않는다.
    func registerSetupAccounts(paths: [String], provider: ProviderKind) {
        var updated = accounts
        AccountStore.removed.subtract(paths)
        for path in paths {
            if let index = updated.firstIndex(where: { $0.id == path }) {
                updated[index].manual = true
                continue
            }
            let enabledCount = updated.filter { $0.provider == provider && $0.enabled }.count
            updated.append(AccountConfig(id: path, provider: provider,
                                         label: AccountDiscovery.defaultLabel(provider: provider, path: path),
                                         enabled: enabledCount < AccountStore.defaultEnabledPerProvider,
                                         manual: true))
        }
        updateAccounts(updated)
    }

    /// 진행 중인 토큰 쓰기가 끝난 뒤 환경을 이전한다. 새 갱신은 완료할 때까지 보류한다.
    func beginAuthenticationSetup() async {
        authenticationSetupCount += 1
        if isRefreshing {
            await withCheckedContinuation { refreshWaiters.append($0) }
        }
    }

    func endAuthenticationSetup() {
        authenticationSetupCount = max(0, authenticationSetupCount - 1)
        if authenticationSetupCount == 0 { refresh() }
    }

    /// 계정을 목록에서 지운다. 다시 탐지해도 돌아오지 않게 기억하고, 앱이 저장한 토큰·표시 값을 정리한다.
    /// CLI 의 설정 디렉토리와 원본 로그인 정보는 지우지 않는다.
    func removeAccount(_ id: String) {
        guard let config = accounts.first(where: { $0.id == id }) else { return }
        if !isDemo { AccountStore.removed.insert(id) }
        usages[id] = nil
        rawResponses[id] = nil
        backoff[id] = nil
        updateAccounts(accounts.filter { $0.id != id })
        history.remove(account: id)
        if isDemo { return }
        try? history.save(to: Self.historyURL)
        Notifier.evaluate(enabledAccounts.map(usage(for:)))
        // 진행 중인 갱신이 토큰을 다시 쓰지 않도록 끝난 뒤에 지운다
        Task {
            if isRefreshing { await withCheckedContinuation { refreshWaiters.append($0) } }
            await AccountFetcher.removeStoredCredentials(provider: config.provider, dir: id)
        }
    }

    func hide(_ id: String) {
        updateAccounts(accounts.map { var a = $0; if a.id == id { a.enabled = false }; return a })
    }

    // MARK: 주기 갱신

    func start() {
        guard !isDemo else { return }
        scheduleTimer()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in UsageModel.shared.screensAsleep = true }
            }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    UsageModel.shared.screensAsleep = false
                    UsageModel.shared.refresh()
                }
            }
        }
        refresh()
    }

    func scheduleTimer() {
        timer?.invalidate()
        let minutes = max(1, UserDefaults.standard.integer(forKey: Prefs.refreshMinutes))
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: true) { _ in
            Task { @MainActor in UsageModel.shared.refresh() }
        }
    }

    /// 창을 열 때: 30초 안에 갱신했으면 건너뛴다
    func refreshIfStale() {
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 30 { return }
        refresh()
    }

    func refresh() {
        guard !isRefreshing, !isDemo, !screensAsleep, authenticationSetupCount == 0 else { return }
        isRefreshing = true
        let targets = enabledAccounts
        Task {
            await resolveVersions()
            await withTaskGroup(of: Void.self) { group in
                for config in targets { group.addTask { await self.refreshAccount(config) } }
            }
            lastUpdated = Date()
            isRefreshing = false
            let waiters = refreshWaiters
            refreshWaiters.removeAll()
            for waiter in waiters { waiter.resume() }
            writeSnapshot(force: false)
            recordHistory()
            Notifier.evaluate(enabledAccounts.map(usage(for:)))
        }
    }

    private func recordHistory() {
        var h = history
        for c in enabledAccounts { h.record(usage(for: c)) }
        guard h != history else { return }
        history = h
        try? h.save(to: Self.historyURL)
    }

    private func resolveVersions() async {
        let d = UserDefaults.standard
        guard versions == nil || versions?.agyPath != d.string(forKey: Prefs.agyPath) else { return }
        versions = await AccountFetcher.versions(claudePath: d.string(forKey: Prefs.claudePath), codexPath: d.string(forKey: Prefs.codexPath),
                                                 agyPath: d.string(forKey: Prefs.agyPath))
    }

    private func refreshAccount(_ config: AccountConfig) async {
        if let b = backoff[config.id], b.until > Date() { return }
        apply(await AccountFetcher.fetch(provider: config.provider, dir: config.id, versions: versions ?? .init()), to: config)
    }

    private func apply(_ outcome: FetchOutcome, to config: AccountConfig) {
        if case .skipped = outcome { return }
        var u = usage(for: config)
        let now = Date()
        switch outcome {
        case let .ok(parsed, email, raw):
            // agy usage는 이메일을 생략한다. 이전 로그인 계정의 주소를 함께 표시하지 않는다.
            u.email = config.provider == .antigravity ? email : (email ?? u.email)
            u.plan = parsed.plan; u.warning = parsed.warning; u.workspaceID = parsed.workspaceID
            u.limits = parsed.limits; u.status = .ok; u.error = nil; u.fetchedAt = now
            rawResponses[config.id] = prettyJSON(raw)
            backoff[config.id] = nil
        case let .expired(msg, email, raw):
            u.email = email ?? u.email; u.status = .expired; u.error = msg
            if let raw { rawResponses[config.id] = prettyJSON(raw) }
        case let .rateLimited(email):
            // 이전 값은 그대로 두고 지수 백오프 (최대 30분)
            let interval = TimeInterval(max(1, UserDefaults.standard.integer(forKey: Prefs.refreshMinutes)) * 60)
            let delay = min(1800, (backoff[config.id]?.delay ?? interval / 2) * 2)
            backoff[config.id] = (now.addingTimeInterval(delay), delay)
            u.email = email ?? u.email
            if u.fetchedAt == nil { u.status = .error }
            u.error = String(localized: "요청 제한(429) — \(Int(delay / 60))분 후 재시도")
        case .skipped:
            return
        case let .failed(msg, email, raw):
            u.email = email ?? u.email; u.status = .error; u.error = msg
            if let raw { rawResponses[config.id] = prettyJSON(raw) }
        }
        usages[config.id] = u
    }

    private func prettyJSON(_ data: Data) -> String {
        guard let o = try? JSONSerialization.jsonObject(with: data),
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) else {
            return String(decoding: data, as: UTF8.self)
        }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: 스냅샷 · 위젯

    /// 임계치·갱신 주기가 바뀌면 위젯도 바로 반영
    func thresholdChanged() { writeSnapshot(force: true) }

    /// 스냅샷은 항상 쓰고, 위젯 리로드는 값이 바뀌었거나 5분이 지났을 때만 (시스템 리로드 예산 절약,
    /// 동시에 위젯의 `앱 실행 필요` 판정이 앱이 살아 있는데도 뜨지 않게).
    private func writeSnapshot(force: Bool) {
        guard !isDemo else { return }
        let snapshot = Snapshot(updatedAt: lastUpdated ?? Date(), accounts: enabledAccounts.map(usage(for:)),
                                threshold: UserDefaults.standard.double(forKey: Prefs.threshold),
                                refreshInterval: TimeInterval(max(1, UserDefaults.standard.integer(forKey: Prefs.refreshMinutes)) * 60))
        do {
            try SnapshotStore.save(snapshot)
            snapshotError = nil
        } catch {
            snapshotError = error.localizedDescription
        }
        var comparable = snapshot
        comparable.updatedAt = .distantPast
        let payload = try? JSONEncoder().encode(comparable)
        if force || payload != lastWidgetPayload || Date().timeIntervalSince(lastWidgetReload) >= 300 {
            lastWidgetPayload = payload
            lastWidgetReload = Date()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
