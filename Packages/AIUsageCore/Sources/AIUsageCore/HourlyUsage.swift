import Foundation

/// CLI 로그에서 읽은 요청 하나의 토큰 수. 대화 내용은 담지 않는다.
public struct TokenEvent: Sendable, Equatable {
    public var date: Date
    public var model: String
    /// 새로 처리한 토큰: 입력 + 캐시 쓰기 + 출력
    public var tokens: Int
    /// 캐시에서 다시 읽은 토큰 (한도에 적게 반영되므로 따로 센다)
    public var cacheRead: Int
    public init(date: Date, model: String, tokens: Int, cacheRead: Int) {
        self.date = date; self.model = model; self.tokens = tokens; self.cacheRead = cacheRead
    }
}

/// 그래프 막대 하나(한 시간 등)의 소비량
public struct UsageBucket: Sendable, Equatable {
    public var start: Date
    public var end: Date
    public var tokens = 0
    public var cacheRead = 0
    /// 앱이 기록한 사용률 증가분(%p)
    public var recorded = 0.0
    /// 기록 전 구간: 첫 기록값을 토큰 비율로 나눈 추정(%p)
    public var estimated = 0.0
    public var percent: Double { recorded + estimated }
}

public enum HourlyUsage {
    /// 막대 하나의 길이: 하루 이하 30분, 주간 1시간, 더 길면 하루
    public static func step(window: TimeInterval) -> TimeInterval {
        window <= 86400 ? 1800 : window <= 8 * 86400 ? 3600 : 86400
    }

    /// 모델별 주간 한도(`weekly/Fable`)면 그 모델의 토큰만 센다
    static func matches(_ e: TokenEvent, _ limit: Limit) -> Bool {
        guard limit.name.hasPrefix("weekly/") else { return true }
        return e.model.lowercased().contains(limit.name.dropFirst(7).lowercased())
    }

    /// 이번 기간 시작부터 `now` 까지의 막대
    public static func buckets(limit: Limit, samples: [UsageSample], events: [TokenEvent], now: Date,
                               timeZone: TimeZone = .current) -> [UsageBucket] {
        guard let window = limit.window, let start = limit.windowStart, now > start else { return [] }
        let step = step(window: window)
        let offset = TimeInterval(timeZone.secondsFromGMT(for: now))
        func index(_ d: Date) -> Int { Int(((d.timeIntervalSince1970 + offset) / step).rounded(.down)) }
        let base = index(start)
        var out = (base...index(now)).map { i -> UsageBucket in
            let s = Date(timeIntervalSince1970: Double(i) * step - offset)
            return UsageBucket(start: s, end: s.addingTimeInterval(step))
        }

        let events = events.filter { $0.date >= start && $0.date <= now && matches($0, limit) }
        for e in events {
            out[index(e.date) - base].tokens += e.tokens
            out[index(e.date) - base].cacheRead += e.cacheRead
        }

        let samples = samples.filter { $0.date >= start && $0.date <= now }
        for (a, b) in zip(samples, samples.dropFirst()) where b.percent > a.percent && b.date > a.date {
            // 앱이 꺼져 있던 사이의 증가분은 시간에 비례해 나눈다
            let span = b.date.timeIntervalSince(a.date)
            for i in index(a.date)...index(b.date) {
                let cell = out[i - base]
                let overlap = min(cell.end, b.date).timeIntervalSince(max(cell.start, a.date))
                if overlap > 0 { out[i - base].recorded += (b.percent - a.percent) * overlap / span }
            }
        }
        // 첫 기록 이전: 그때까지 쓴 사용률을 토큰 비율로 나눈다
        let first = samples.first ?? UsageSample(date: now, percent: limit.percent)
        let before = events.filter { $0.date <= first.date }
        let total = before.reduce(0) { $0 + $1.tokens }
        if total > 0 {
            for e in before { out[index(e.date) - base].estimated += first.percent * Double(e.tokens) / Double(total) }
        }
        return out
    }
}

extension UsageFormat {
    /// `950`, `12.3K`, `4.5M`
    public static func tokens(_ n: Int) -> String {
        switch n {
        case ..<1000: return "\(n)"
        case ..<999_950: return String(format: "%.1fK", Double(n) / 1000)
        default: return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }
}
