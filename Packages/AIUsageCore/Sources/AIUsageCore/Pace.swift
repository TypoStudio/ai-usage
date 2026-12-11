import Foundation

/// 지금까지의 평균 속도로 계속 쓸 때의 예상
public enum UsageForecast: Sendable, Equatable {
    /// 이미 100%
    case exhausted
    /// 리셋 전에 다 쓴다
    case runsOut(Date)
    /// 리셋까지 남는다. `percent` 는 리셋 시점의 예상 사용률
    case lasts(percent: Double)
}

extension Limit {
    /// 창에서 지난 시간. 창 길이·리셋 시각을 모르거나 이미 리셋됐으면 nil
    private func elapsed(at date: Date) -> TimeInterval? {
        guard let window, window > 0, let resetsAt, resetsAt > date else { return nil }
        return max(0, window - resetsAt.timeIntervalSince(date))
    }

    /// 적정 사용량(%): 리셋 때 정확히 100% 가 되도록 고르게 쓸 때 지금 있어야 할 위치
    public func expectedPercent(at date: Date = Date()) -> Double? {
        guard let window, let e = elapsed(at: date) else { return nil }
        return e / window * 100
    }

    /// 창 시작부터 `measuredAt`(값을 조회한 시각)까지의 평균 속도로 계속 쓸 때 리셋 시점의 사용률(%). 100 을 넘을 수 있다.
    /// 창이 막 시작해 지난 시간이 3% 미만이면 표본이 작아 예측하지 않는다(5시간 창 9분, 주간 창 약 5시간).
    public func projectedPercent(measuredAt: Date) -> Double? {
        guard let window, let e = elapsed(at: measuredAt), e >= window * 0.03 else { return nil }
        return percent * window / e
    }

    /// 같은 속도로 계산한 소진 예상
    public func forecast(measuredAt: Date) -> UsageForecast? {
        guard let window, let resetsAt, let e = elapsed(at: measuredAt) else { return nil }
        if percent >= 100 { return .exhausted }
        guard let projected = projectedPercent(measuredAt: measuredAt) else { return nil }
        if projected <= 100 { return .lasts(percent: projected) }
        return .runsOut(resetsAt.addingTimeInterval(e * 100 / percent - window))
    }
}

extension AccountUsage {
    /// 리셋 전에 다 쓸 것으로 보이는 한도 중 가장 먼저 닿는 것
    public func soonestRunOut(among limits: [Limit]) -> (limit: Limit, date: Date)? {
        guard let fetchedAt else { return nil }
        return limits.compactMap { l -> (limit: Limit, date: Date)? in
            if case let .runsOut(d)? = l.forecast(measuredAt: fetchedAt) { return (l, d) }
            return nil
        }.min { $0.date < $1.date }
    }
}
