import Foundation

public enum DayStatus: Equatable, Sendable {
    case over
    case on
    case under
    case unknown
}

public enum SliceKind: Equatable, Sendable {
    case measured
    case estimated
    case partial
    case unknown
}

public struct PaceSlice: Equatable, Sendable {
    public var index: Int
    public var start: Date
    public var end: Date
    public var midpoint: Date
    public var londonDate: String
    public var points: Double?
    public var kind: SliceKind
}

public struct PaceReport: Equatable, Sendable {
    public var slices: [PaceSlice]
    public var todayIndex: Int
    public var weeklyUsedPercent: Double
    public var todayWeeklyPoints: Double?
    public var todaySlicePercent: Double?
    public var todayKind: SliceKind
    public var dayStatus: DayStatus
    public var expectedTodayPoints: Double
    public var remainingPercent: Double
    public var futureDays: Int
    public var weekHasRoom: Bool
    public var windowStart: Date
    public var reset: Date
    public var weekLinearStatus: DayStatus
    public var sliceBudget: Double
}

public enum Pace {
    public static func evaluate(
        now: Date,
        usedPercent: Double,
        resetsAt: Date,
        windowDurationMins: Double,
        samples: [UsageSample],
        buckets: [DailyBucket]
    ) -> PaceReport? {
        guard windowDurationMins > 0, windowDurationMins.isFinite, usedPercent.isFinite else { return nil }
        let used = min(100, max(0, usedPercent))
        let duration = windowDurationMins * 60
        let windowStart = resetsAt.addingTimeInterval(-duration)
        guard now >= windowStart, now < resetsAt else { return nil }
        let calendar = LondonClock.calendar()

        let relevant = samples
            .filter { sample in
                guard let sampleReset = sample.resetsAt, sameReset(sampleReset, resetsAt), sample.usedPercent != nil else {
                    return false
                }
                return true
            }
            .sorted { $0.sampledAt < $1.sampledAt }

        var slices: [PaceSlice] = []
        var start = windowStart
        while start < resetsAt {
            guard let day = calendar.dateInterval(of: .day, for: start) else { return nil }
            let end = min(day.end, resetsAt)
            guard end > start else { return nil }
            let midpoint = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
            let measured = consumption(start: start, end: end, now: now, samples: relevant, isWindowStart: start == windowStart)
            slices.append(PaceSlice(
                index: slices.count,
                start: start,
                end: end,
                midpoint: midpoint,
                londonDate: LondonClock.isoDate(start),
                points: measured?.points,
                kind: measured?.kind ?? .unknown
            ))
            start = end
        }

        applyEstimates(usedPercent: used, buckets: buckets, slices: &slices)

        guard let index = slices.firstIndex(where: { now >= $0.start && now < $0.end }) else { return nil }
        let today = slices[index]
        let budget = today.end.timeIntervalSince(today.start) / duration * 100
        let expectedToday = now.timeIntervalSince(today.start) / duration * 100
        let dayStatus = status(actual: today.points, expected: expectedToday, kind: today.kind)
        let elapsed = min(1, max(0, now.timeIntervalSince(windowStart) / duration))
        let future = slices.count - index - 1
        let remaining = 100 - used
        let futureBudget = resetsAt.timeIntervalSince(today.end) / duration * 100
        let room = remaining + 0.000_001 >= futureBudget

        return PaceReport(
            slices: slices,
            todayIndex: index,
            weeklyUsedPercent: used,
            todayWeeklyPoints: today.points,
            todaySlicePercent: today.points.map { $0 / budget * 100 },
            todayKind: today.kind,
            dayStatus: dayStatus,
            expectedTodayPoints: expectedToday,
            remainingPercent: remaining,
            futureDays: future,
            weekHasRoom: room,
            windowStart: windowStart,
            reset: resetsAt,
            weekLinearStatus: status(actual: used, expected: elapsed * 100, kind: .measured),
            sliceBudget: budget
        )
    }

    public static func menuTitle(todaySlicePercent: Double?, todayKind: SliceKind, dayStatus: DayStatus, weeklyUsed: Double?) -> String {
        if let todaySlicePercent, todayKind == .measured || todayKind == .estimated {
            let rounded = Int(todaySlicePercent.rounded())
            if dayStatus == .over {
                return "\(rounded)% over"
            }
            return "\(rounded)%"
        }
        if let weeklyUsed {
            return "\(Int(weeklyUsed.rounded()))% wk"
        }
        return "Quota"
    }

    private struct Measured {
        var points: Double
        var kind: SliceKind
    }

    private static func consumption(start: Date, end: Date, now: Date, samples: [UsageSample], isWindowStart: Bool) -> Measured? {
        let horizon = min(now, end)
        guard horizon > start else { return nil }
        let baseline = samples.last { $0.sampledAt <= start }
        let inside = samples.filter { $0.sampledAt > start && $0.sampledAt <= horizon }
        guard let endSample = inside.last, let endUsed = endSample.usedPercent else {
            return nil
        }
        // A new weekly allowance starts at zero, even without a reading at the reset instant.
        if isWindowStart {
            return Measured(points: max(0, endUsed), kind: .measured)
        }
        if let baseline, let baseUsed = baseline.usedPercent {
            return Measured(points: max(0, endUsed - baseUsed), kind: .measured)
        }
        guard let first = inside.first, let firstUsed = first.usedPercent, endSample.sampledAt > first.sampledAt else {
            return nil
        }
        return Measured(points: max(0, endUsed - firstUsed), kind: .partial)
    }

    private static func applyEstimates(usedPercent: Double, buckets: [DailyBucket], slices: inout [PaceSlice]) {
        let dates = Set(slices.map(\.londonDate))
        let matched = buckets.filter { dates.contains($0.startDate) }
        let sum = matched.reduce(Int64(0)) { $0 + max(0, $1.tokens) }
        guard sum > 0 else { return }
        for index in slices.indices where slices[index].kind == .unknown {
            guard let bucket = matched.first(where: { $0.startDate == slices[index].londonDate }) else { continue }
            slices[index].points = usedPercent * Double(max(0, bucket.tokens)) / Double(sum)
            slices[index].kind = .estimated
        }
    }

    private static func status(actual: Double?, expected: Double, kind: SliceKind) -> DayStatus {
        guard let actual else { return .unknown }
        switch kind {
        case .unknown:
            return .unknown
        case .partial:
            return actual > expected + QuotaTiming.tolerance ? .over : .unknown
        case .measured, .estimated:
            if actual > expected + QuotaTiming.tolerance { return .over }
            if actual < expected - QuotaTiming.tolerance { return .under }
            return .on
        }
    }

    private static func sameReset(_ lhs: Date, _ rhs: Date) -> Bool {
        abs(lhs.timeIntervalSince(rhs)) < 1
    }
}

public enum UsageStats {
    private struct Group {
        var resetsAt: Date
        var samples: [UsageSample]
    }

    /// Readings whose reset times land within half an hour are one week.
    private static func weekKey(_ resetsAt: Date, existing: [Int: Group]) -> Int {
        let stamp = resetsAt.timeIntervalSince1970
        if let match = existing.first(where: { abs(Double($0.key) - stamp) < 1_800 }) {
            return match.key
        }
        return Int(stamp.rounded())
    }

    public static func weeks(samples: [UsageSample], now: Date) -> [WeekStat] {
        var groups: [Int: Group] = [:]
        for sample in samples {
            guard let resetsAt = sample.resetsAt, sample.usedPercent != nil else { continue }
            let key = weekKey(resetsAt, existing: groups)
            var group = groups[key] ?? Group(resetsAt: resetsAt, samples: [])
            if resetsAt > group.resetsAt { group.resetsAt = resetsAt }
            group.samples.append(sample)
            groups[key] = group
        }
        return groups.values.map { group in
            let ordered = group.samples.sorted { $0.sampledAt < $1.sampledAt }
            let complete = group.resetsAt <= now
            let used: Double
            if complete {
                used = ordered.compactMap(\.usedPercent).max() ?? 0
            } else {
                used = ordered.last?.usedPercent ?? 0
            }
            return WeekStat(resetsAt: group.resetsAt, usedPercent: min(100, max(0, used)), complete: complete)
        }
        .sorted { $0.resetsAt > $1.resetsAt }
    }

    public static func totals(samples: [UsageSample], now: Date) -> UsageTotals {
        let ordered = samples.sorted { $0.sampledAt < $1.sampledAt }
        let weeks = weeks(samples: samples, now: now)
        var buckets: [String: (Date, Int64)] = [:]
        for sample in ordered {
            for bucket in sample.dailyBuckets where bucket.tokens >= 0 {
                if let existing = buckets[bucket.startDate], existing.0 > sample.sampledAt { continue }
                buckets[bucket.startDate] = (sample.sampledAt, bucket.tokens)
            }
        }
        let recorded = buckets.values.reduce(Int64(0)) { $0 + $1.1 }
        let completedWeeks = weeks.filter(\.complete)
        let completedAverage = completedWeeks.isEmpty
            ? nil
            : completedWeeks.map(\.usedPercent).reduce(0, +) / Double(completedWeeks.count)
        let currentWeek = weeks.first { !$0.complete }?.usedPercent
        return UsageTotals(
            lifetimeTokens: ordered.last { $0.lifetimeTokens != nil }?.lifetimeTokens,
            peakDailyTokens: ordered.last { $0.peakDailyTokens != nil }?.peakDailyTokens,
            recordedTokens: recorded,
            weeks: weeks.count,
            completedWeekAveragePercent: completedAverage,
            currentWeekPercent: currentWeek
        )
    }
}
