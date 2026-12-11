import Foundation

public struct UsageSample: Codable, Sendable, Equatable {
    public var date: Date
    public var percent: Double
    public init(date: Date, percent: Double) { self.date = date; self.percent = percent }
}

/// 한도별 이번 기간의 사용률 기록(상세 패널 그래프용). 이메일·토큰은 넣지 않는다.
public struct UsageHistory: Codable, Sendable, Equatable {
    /// `계정 ID|한도 이름` → 시간순 표본
    public private(set) var samples: [String: [UsageSample]] = [:]

    public init() {}

    static func key(_ account: String, _ limit: String) -> String { "\(account)|\(limit)" }

    /// 조회에 성공한 값을 덧붙인다. 이전 기간의 표본은 버리고, 값이 그대로면 마지막 표본의 시각만 늘린다.
    public mutating func record(_ usage: AccountUsage) {
        guard usage.status == .ok, let date = usage.fetchedAt else { return }
        for l in usage.limits {
            guard let start = l.windowStart else { continue }
            let key = Self.key(usage.id, l.name)
            var list = (samples[key] ?? []).filter { $0.date >= start }
            if let last = list.last, date <= last.date { continue }
            let percent = (l.percent * 10).rounded() / 10
            if list.count >= 2, list[list.count - 1].percent == percent, list[list.count - 2].percent == percent {
                list[list.count - 1].date = date
            } else {
                list.append(UsageSample(date: date, percent: percent))
            }
            samples[key] = list
        }
    }

    /// 이번 기간에 속한 표본
    public func current(account: String, limit: Limit) -> [UsageSample] {
        guard let start = limit.windowStart else { return [] }
        return (samples[Self.key(account, limit.name)] ?? []).filter { $0.date >= start }
    }

    public mutating func remove(account: String) {
        samples = samples.filter { !$0.key.hasPrefix("\(account)|") }
    }

    public static func load(from url: URL) -> UsageHistory {
        (try? Data(contentsOf: url)).flatMap { try? SnapshotStore.decoder.decode(UsageHistory.self, from: $0) } ?? UsageHistory()
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SnapshotStore.encoder.encode(self).write(to: url, options: .atomic)
    }
}

extension Limit {
    /// 이번 기간이 시작된 시각
    public var windowStart: Date? {
        guard let window, window > 0, let resetsAt else { return nil }
        return resetsAt.addingTimeInterval(-window)
    }
}
