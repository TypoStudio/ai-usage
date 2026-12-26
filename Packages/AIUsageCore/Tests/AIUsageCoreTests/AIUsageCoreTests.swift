import Foundation
import Testing
@testable import AIUsageCore
@testable import AIUsageFetch

@Test func claudeLimitsMapToRings() throws {
    let json = """
    {"limits":[
      {"kind":"session","percent":3,"severity":"normal","resets_at":"2026-09-18T05:40:00.234636+00:00","scope":null},
      {"kind":"weekly_all","percent":11,"severity":"normal","resets_at":"2026-09-24T00:00:00.234665+00:00","scope":null},
      {"kind":"weekly_scoped","percent":12,"severity":"warning","resets_at":"2026-09-24T00:00:00+00:00",
       "scope":{"model":{"id":null,"display_name":"Fable"},"surface":null}}
    ]}
    """
    let u = try UsageParser.parseClaude(Data(json.utf8), subscriptionType: "max")
    #expect(u.plan == "max")
    #expect(u.limits.map(\.name) == ["session", "weekly_all", "weekly/Fable"])
    #expect(u.limits.map(\.ring) == [.outer, .middle, .inner])
    #expect(u.limits[2].severity == "warning")
    #expect(u.limits[0].severity == nil)
    #expect(u.limits[0].resetsAt == UsageParser.parseISO("2026-09-18T05:40:00.234Z"))
}

@Test func claudeInnerRingFallsBackToFirstScoped() throws {
    let json = """
    {"limits":[{"kind":"weekly_scoped","percent":5,"scope":{"model":{"display_name":"Opus"}}}]}
    """
    let u = try UsageParser.parseClaude(Data(json.utf8), subscriptionType: nil)
    #expect(u.limits.first?.ring == .inner)
}

@Test func claudeErrorBody() {
    let json = #"{"type":"error","error":{"type":"authentication_error","message":"OAuth token has expired."}}"#
    #expect(throws: UsageParseError.invalid("OAuth token has expired.")) {
        try UsageParser.parseClaude(Data(json.utf8), subscriptionType: nil)
    }
}

@Test func codexWindowsMapByLength() throws {
    let json = """
    {"account_id":"ws-1","plan_type":"team",
     "rate_limit":{"primary_window":{"used_percent":100,"limit_window_seconds":604800,"reset_after_seconds":100,"reset_at":1789956101},
                   "secondary_window":{"used_percent":40,"limit_window_seconds":18000,"reset_after_seconds":60}},
     "rate_limit_reached_type":{"type":"workspace_owner_credits_depleted","details":null}}
    """
    let now = Date(timeIntervalSince1970: 1000)
    let u = try UsageParser.parseCodex(Data(json.utf8), now: now)
    #expect(u.plan == "team")
    #expect(u.warning == "workspace_owner_credits_depleted")
    #expect(u.workspaceID == "ws-1")
    #expect(u.limits.map(\.name) == ["5h", "7d"])
    #expect(u.limits.map(\.ring) == [.outer, .middle])
    #expect(u.limits[0].resetsAt == Date(timeIntervalSince1970: 1060))
    #expect(u.limits[1].resetsAt == Date(timeIntervalSince1970: 1789956101))
}

@Test func codexNullSecondary() throws {
    let json = #"{"rate_limit":{"primary_window":{"used_percent":7,"limit_window_seconds":604800},"secondary_window":null}}"#
    let u = try UsageParser.parseCodex(Data(json.utf8))
    #expect(u.limits.count == 1)
    #expect(u.limits[0].resetsAt == nil)
}

@Test func codexErrorDetail() {
    #expect(throws: UsageParseError.invalid("Unauthorized")) {
        try UsageParser.parseCodex(Data(#"{"detail":"Unauthorized"}"#.utf8))
    }
}

@Test func jwtEmail() {
    // {"email":"a@b.com"} → base64url, 패딩 없음
    let payload = Data(#"{"email":"a@b.com"}"#.utf8).base64EncodedString()
        .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    #expect(UsageParser.emailFromJWT("x.\(payload).y") == "a@b.com")
    #expect(UsageParser.emailFromJWT("garbage") == nil)
}

@Test func keychainServiceMatchesClaudeCode() {
    // `printf %s /tmp/x | shasum -a 256 | cut -c1-8` 과 같아야 한다
    let svc = AccountDiscovery.claudeKeychainService(configDir: "/tmp/x")
    #expect(svc == "Claude Code-credentials-2e56aa36")
    #expect(AccountDiscovery.claudeKeychainService(configDir: "/Users/a/.claude") == "Claude Code-credentials")
}

@Test func labels() {
    #expect(AccountDiscovery.defaultLabel(provider: .claude, path: "/Users/a/.claude-two") == "cld2")
    #expect(AccountDiscovery.defaultLabel(provider: .claude, path: "/Users/a/.claude") == "cld")
    #expect(AccountDiscovery.defaultLabel(provider: .codex, path: "/Users/a/.codex-lms") == "cdx-lms")
    #expect(AccountDiscovery.defaultLabel(provider: .codex, path: "/Users/a/.codex") == "cdx")
}

@Test func discoveryOrderAndMarkers() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    for (dir, file) in [(".claude-lms", ".claude.json"), (".claude-two", ".claude.json"), (".claude-one", ".claude.json"),
                        (".claude-shared", "x"), (".codex-one", "auth.json")] {
        let d = home.appendingPathComponent(dir)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: d.appendingPathComponent(file).path, contents: Data())
    }
    let found = AccountDiscovery.discover(home: home).map { ($0.provider, ($0.path as NSString).lastPathComponent) }
    #expect(found.map(\.1) == [".claude-one", ".claude-two", ".claude-lms", ".codex-one"])
    #expect(found.map(\.0) == [.claude, .claude, .claude, .codex])
}

@Test func remainingFormat() {
    let now = Date(timeIntervalSince1970: 0)
    #expect(UsageFormat.remaining(until: Date(timeIntervalSince1970: 4 * 3600 + 54 * 60), now: now) == "4h 54m")
    #expect(UsageFormat.remaining(until: Date(timeIntervalSince1970: 6 * 86400 + 11 * 3600 + 5), now: now) == "6d 11h")
    #expect(UsageFormat.remaining(until: Date(timeIntervalSince1970: -5), now: now) == "0h 00m")
    #expect(UsageFormat.remaining(until: nil, now: now) == "-")
}

@Test func snapshotRoundTrip() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: url) }
    let s = Snapshot(updatedAt: Date(timeIntervalSince1970: 1_000_000), accounts: [
        AccountUsage(id: "/a", provider: .codex, label: "cdx1", limits: [Limit(name: "7d", percent: 50, resetsAt: nil, ring: .middle)]),
    ])
    try SnapshotStore.save(s, to: url)
    let back = SnapshotStore.load(from: url)
    #expect(back.updatedAt == s.updatedAt)
    #expect(back.accounts == s.accounts)
}

@Test func staleAfterFollowsRefreshInterval() {
    #expect(Snapshot(updatedAt: Date(), accounts: []).staleAfter == 600)
    #expect(Snapshot(updatedAt: Date(), accounts: [], refreshInterval: 120).staleAfter == 600)
    #expect(Snapshot(updatedAt: Date(), accounts: [], refreshInterval: 600).staleAfter == 1260)
}

@Test func shortCodexWindowName() throws {
    let json = #"{"rate_limit":{"primary_window":{"used_percent":1,"limit_window_seconds":1800}}}"#
    #expect(try UsageParser.parseCodex(Data(json.utf8)).limits.first?.name == "30m")
}

@Test func antigravityBucketsMapToRings() throws {
    let json = """
    {"groups":[
      {"displayName":"Gemini Models","buckets":[
        {"bucketId":"gemini-weekly","window":"weekly","remainingFraction":0.9954,"resetTime":"2026-10-21T00:42:42Z"},
        {"bucketId":"gemini-5h","window":"5h","remainingFraction":0.75,"resetTime":"2026-10-14T05:54:34Z"}]},
      {"displayName":"Claude and GPT models","buckets":[
        {"bucketId":"3p-weekly","window":"weekly","remainingFraction":1},
        {"bucketId":"3p-5h","window":"5h","remainingFraction":0.5}]}
    ]}
    """
    let u = try UsageParser.parseAntigravity(Data(json.utf8), plan: "Antigravity")
    #expect(u.plan == "Antigravity")
    #expect(u.limits.map(\.name) == ["gemini-5h", "gemini-weekly", "3p-weekly", "3p-5h"])
    #expect(u.limits.map(\.ring) == [.outer, .middle, .inner, nil])
    #expect(abs(u.limits[0].percent - 25) < 0.001)
    #expect(u.limits[2].percent == 0)
    #expect(u.limits[1].resetsAt == UsageParser.parseISO("2026-10-21T00:42:42Z"))
}

@Test func antigravityErrorBody() {
    let json = #"{"error":{"code":403,"message":"You do not have a valid license of this product.","status":"PERMISSION_DENIED"}}"#
    #expect(throws: UsageParseError.invalid("You do not have a valid license of this product.")) {
        try UsageParser.parseAntigravity(Data(json.utf8), plan: nil)
    }
}

@Test func antigravityDiscoveryAndLabel() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let root = home.appendingPathComponent(".gemini")
    let cli = root.appendingPathComponent("antigravity-cli")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    #expect(AccountDiscovery.manualAccount(at: root) == nil)
    try Data().write(to: cli)
    #expect(AccountDiscovery.discover(home: home).isEmpty)
    #expect(AccountDiscovery.manualAccount(at: cli) == nil)
    try fm.removeItem(at: cli)
    try fm.createDirectory(at: cli, withIntermediateDirectories: false)
    let expected = DiscoveredAccount(provider: .antigravity, path: root.path)
    #expect(AccountDiscovery.discover(home: home) == [expected])
    #expect(AccountDiscovery.manualAccount(at: root) == expected)
    #expect(AccountDiscovery.manualAccount(at: cli) == expected)
    #expect(AccountDiscovery.defaultLabel(provider: .antigravity, path: root.path) == "agy")
}

@Test func antigravityCLIUsage() async throws {
    let cli = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: cli) }
    let script = """
    #!/bin/sh
    [ "$*" = "usage --json" ] || { echo 'unexpected arguments'; exit 1; }
    echo '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"buckets":[
      {"id":"gemini-weekly","remaining_fraction":0.00416,"reset_time":"2027-01-01T12:37:29Z"}
    ]}]}}}'
    """
    try script.write(to: cli, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
    let result = await AccountFetcher.fetch(provider: .antigravity, dir: "/tmp/.gemini", versions: .init(agyPath: cli.path))
    guard case let .ok(u, _, _) = result else { Issue.record("agy usage failed"); return }
    let weekly = try #require(u.limits.first)
    #expect(weekly.name == "gemini-weekly")
    #expect(weekly.ring == .middle)
    #expect(weekly.window == Limit.week)
    #expect(abs(weekly.percent - 99.584) < 0.001)
    #expect(weekly.resetsAt == UsageParser.parseISO("2027-01-01T12:37:29Z"))
}

@Test func antigravityRejectsInvalidUsage() {
    for json in [
        #"{"status":"ERROR","command":{"name":"usage","data":{"groups":[]}}}"#,
        #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"buckets":[{"id":"gemini-weekly"}]}]}}}"#
    ] {
        #expect(throws: UsageParseError.self) { try UsageParser.parseAntigravity(Data(json.utf8), plan: nil) }
    }
}

@Test func discoversDefaultClaudeDir() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let dir = home.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    #expect(AccountDiscovery.discover(home: home).isEmpty)  // ~/.claude.json 없음
    FileManager.default.createFile(atPath: home.appendingPathComponent(".claude.json").path, contents: Data())
    #expect(AccountDiscovery.discover(home: home).map(\.path) == [dir.path])
    #expect(AccountDiscovery.manualAccount(at: dir)?.provider == .claude)
    #expect(AccountDiscovery.claudeConfigFile(dir: dir.path) == home.appendingPathComponent(".claude.json").path)

    // 설정 마법사 이후처럼 ~/.claude 가 계정 디렉토리 링크면 중복으로 잡지 않는다
    try FileManager.default.removeItem(at: dir)
    let one = home.appendingPathComponent(".claude-one")
    try FileManager.default.createDirectory(at: one, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: one.appendingPathComponent(".claude.json").path, contents: Data())
    try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: one)
    #expect(AccountDiscovery.discover(home: home).map(\.path) == [one.path])
}

@Test func discoversDefaultCodexDir() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let dir = home.appendingPathComponent(".codex")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    #expect(AccountDiscovery.discover(home: home).isEmpty)  // auth.json 없음
    FileManager.default.createFile(atPath: dir.appendingPathComponent("auth.json").path, contents: Data())
    let found = AccountDiscovery.discover(home: home)
    #expect(found.map(\.path) == [dir.path])
    #expect(found.map(\.provider) == [.codex])
    #expect(AccountDiscovery.manualAccount(at: dir)?.provider == .codex)

    // 설정 마법사 이후처럼 ~/.codex 가 계정 디렉토리 링크면 중복으로 잡지 않는다
    try FileManager.default.removeItem(at: dir)
    let one = home.appendingPathComponent(".codex-one")
    try FileManager.default.createDirectory(at: one, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: one.appendingPathComponent("auth.json").path, contents: Data())
    try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: one)
    #expect(AccountDiscovery.discover(home: home).map(\.path) == [one.path])
}

@Test func paceAndForecast() {
    let start = Date(timeIntervalSince1970: 0)
    func limit(_ p: Double) -> Limit { Limit(name: "5h", percent: p, resetsAt: start.addingTimeInterval(18000), window: 18000) }
    let half = start.addingTimeInterval(9000)
    #expect(limit(10).expectedPercent(at: half) == 50)
    #expect(limit(25).forecast(measuredAt: half) == .lasts(percent: 50))
    #expect(limit(50).forecast(measuredAt: half) == .lasts(percent: 100))
    // 9000초에 80% → 11250초에 100%
    #expect(limit(80).forecast(measuredAt: half) == .runsOut(start.addingTimeInterval(11250)))
    #expect(limit(0).forecast(measuredAt: half) == .lasts(percent: 0))
    #expect(limit(100).forecast(measuredAt: half) == .exhausted)
    #expect(limit(80).projectedPercent(measuredAt: half) == 160)
    #expect(limit(5).projectedPercent(measuredAt: start.addingTimeInterval(60)) == nil)
    // 창 초반, 이미 리셋됨, 창 길이·리셋 시각 모름
    #expect(limit(5).forecast(measuredAt: start.addingTimeInterval(60)) == nil)
    #expect(limit(5).expectedPercent(at: start.addingTimeInterval(18000)) == nil)
    #expect(Limit(name: "x", percent: 5, resetsAt: half).expectedPercent(at: start) == nil)
    #expect(Limit(name: "x", percent: 5, resetsAt: nil, window: 18000).forecast(measuredAt: start) == nil)
}

@Test func soonestRunOutPicksEarliest() {
    let t = Date(timeIntervalSince1970: 1_000_000)
    let a = Limit(name: "5h", percent: 80, resetsAt: t.addingTimeInterval(9000), window: Limit.fiveHours)
    let b = Limit(name: "7d", percent: 90, resetsAt: t.addingTimeInterval(Limit.week / 2), window: Limit.week)
    let c = Limit(name: "ok", percent: 1, resetsAt: t.addingTimeInterval(9000), window: Limit.fiveHours)
    let u = AccountUsage(id: "/a", provider: .codex, label: "cdx1", limits: [c, b, a], fetchedAt: t)
    #expect(u.soonestRunOut(among: u.limits)?.limit.name == "5h")
    #expect(u.soonestRunOut(among: [c]) == nil)
}

@Test func parsersFillWindow() throws {
    let claude = #"{"limits":[{"kind":"session","percent":1},{"kind":"weekly_all","percent":1},{"kind":"weekly_scoped","percent":1},{"kind":"new","percent":1}]}"#
    #expect(try UsageParser.parseClaude(Data(claude.utf8), subscriptionType: nil).limits.map(\.window) == [18000, 604800, 604800, nil])
    let codex = #"{"rate_limit":{"primary_window":{"used_percent":1,"limit_window_seconds":1800}}}"#
    #expect(try UsageParser.parseCodex(Data(codex.utf8)).limits.first?.window == 1800)
    let agy = #"{"groups":[{"buckets":[{"bucketId":"gemini-5h"},{"bucketId":"gemini-weekly"},{"bucketId":"3p-weekly"}]}]}"#
    #expect(try UsageParser.parseAntigravity(Data(agy.utf8), plan: nil).limits.map(\.window) == [18000, 604800, 604800])
}

@Test func historyRecordsCurrentWindowOnly() throws {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func usage(_ minutes: Double, _ p: Double, reset: Date, status: AccountStatus = .ok) -> AccountUsage {
        AccountUsage(id: "/a", provider: .codex, label: "x", limits: [Limit(name: "5h", percent: p, resetsAt: reset, window: Limit.fiveHours)],
                     status: status, fetchedAt: t0.addingTimeInterval(minutes * 60))
    }
    let reset = t0.addingTimeInterval(Limit.fiveHours)
    var h = UsageHistory()
    for (m, p) in [(1.0, 5.0), (2, 5), (3, 5), (4, 8), (4, 9)] { h.record(usage(m, p, reset: reset)) }
    h.record(usage(5, 50, reset: reset, status: .error))
    let l = usage(0, 0, reset: reset).limits[0]
    // 같은 값은 양 끝만, 같은 시각·실패한 조회는 무시
    #expect(h.current(account: "/a", limit: l) == [1.0, 3, 4].map { UsageSample(date: t0.addingTimeInterval($0 * 60), percent: $0 == 4 ? 8 : 5) })

    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: url) }
    try h.save(to: url)
    #expect(UsageHistory.load(from: url) == h)

    // 리셋되면 이전 기간은 버린다
    let next = reset.addingTimeInterval(Limit.fiveHours)
    h.record(usage(301, 1, reset: next))
    #expect(h.samples["/a|5h"]?.map(\.percent) == [1])
    h.remove(account: "/a")
    #expect(h.samples.isEmpty)
}

@Test func hourlyBucketsSplitRecordedAndEstimated() {
    let t0 = Date(timeIntervalSince1970: 1_000_800)   // 정시
    let limit = Limit(name: "weekly/Fable", percent: 30, resetsAt: t0.addingTimeInterval(Limit.week), window: Limit.week)
    func at(_ h: Double) -> Date { t0.addingTimeInterval(h * 3600) }
    let events = [TokenEvent(date: at(0.5), model: "claude-fable-5", tokens: 100, cacheRead: 7),
                  TokenEvent(date: at(1.5), model: "claude-fable-5", tokens: 300, cacheRead: 0),
                  TokenEvent(date: at(1.6), model: "claude-opus-5", tokens: 999, cacheRead: 0),
                  TokenEvent(date: at(-1), model: "claude-fable-5", tokens: 999, cacheRead: 0)]
    let samples = [UsageSample(date: at(2), percent: 20), UsageSample(date: at(4), percent: 30)]
    let b = HourlyUsage.buckets(limit: limit, samples: samples, events: events, now: at(4), timeZone: TimeZone(secondsFromGMT: 0)!)
    #expect(b.map(\.tokens) == [100, 300, 0, 0, 0])
    #expect(b[0].cacheRead == 7)
    #expect(b.map(\.estimated) == [5, 15, 0, 0, 0])
    #expect(b.map(\.recorded) == [0, 0, 5, 5, 0])
}

@Test func tokenFormat() {
    #expect(UsageFormat.tokens(950) == "950")
    #expect(UsageFormat.tokens(12_345) == "12.3K")
    #expect(UsageFormat.tokens(999_960) == "1.0M")
}

@Test func tokenLogsAreDedupedAndReadIncrementally() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("projects/p/a.jsonl")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    func line(_ id: String) -> String {
        #"{"type":"assistant","timestamp":"2026-12-11T02:23:35.449Z","message":{"id":"\#(id)","model":"claude-fable-5","usage":{"input_tokens":2,"output_tokens":3,"cache_creation_input_tokens":5,"cache_read_input_tokens":100}}}"#
    }
    try (line("m1") + "\n" + line("m1") + "\n" + #"{"type":"user","message":"\"usage\""}"# + "\n" + line("m2").prefix(40)).write(to: file, atomically: false, encoding: .utf8)
    let reader = TokenLogReader()
    let first = await reader.events(provider: .claude, dir: dir.path, since: .distantPast)
    #expect(first?.count == 1)
    #expect(first?.first?.tokens == 10)
    #expect(first?.first?.cacheRead == 100)
    // 쓰다 만 줄이 완성되면 이어서 읽는다
    let h = try FileHandle(forWritingTo: file)
    try h.seekToEnd()
    try h.write(contentsOf: Data((line("m2").dropFirst(40) + "\n").utf8))
    try h.close()
    #expect(await reader.events(provider: .claude, dir: dir.path, since: .distantPast)?.count == 2)
    #expect(await reader.events(provider: .antigravity, dir: dir.path, since: .distantPast) == nil)
}

@Test func codexTokenLogs() {
    let l = #"{"timestamp":"2026-12-09T02:28:38.642Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":50},"last_token_usage":{"input_tokens":40,"cached_input_tokens":30,"output_tokens":5}}}}"# + "\n"
    var out: [String: TokenEvent] = [:]
    _ = TokenLogReader.scan(Data((l + l).utf8), from: 0, provider: .codex, file: "r", into: &out)
    #expect(out.values.map(\.tokens) == [15])
    #expect(out.values.map(\.cacheRead) == [30])
}
