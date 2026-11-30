import Foundation

public struct BudgetGuideDay: Identifiable, Equatable, Sendable {
    public var id: Int
    public var start: Date
    public var isToday: Bool
    public var isFuture: Bool
    public var basePercent: Double
    public var usedPercent: Double?
    public var guidePercent: Double?
    public var kind: SliceKind
}

public struct DailyBudgetGuide: Equatable, Sendable {
    public var days: [BudgetGuideDay]
    public var fullDayWeeklyPoints: Double
    public var bufferWeeklyPoints: Double

    public init(pace: PaceReport) {
        let duration = pace.reset.timeIntervalSince(pace.windowStart)
        fullDayWeeklyPoints = 86_400 / duration * 100
        let today = pace.slices[pace.todayIndex]
        let futureDuration = pace.reset.timeIntervalSince(today.end)
        let futureBase = futureDuration / duration * 100
        bufferWeeklyPoints = futureDuration > 0 ? pace.remainingPercent - futureBase : 0
        let fullDayPoints = fullDayWeeklyPoints
        days = pace.slices.map { slice in
            let seconds = slice.end.timeIntervalSince(slice.start)
            let future = slice.index > pace.todayIndex
            // Distribute the remaining allowance once, by hours, across future days.
            // It includes today's unspent share and all earlier surplus or overspend.
            let guidePoints = future && futureDuration > 0
                ? pace.remainingPercent * seconds / futureDuration
                : nil
            return BudgetGuideDay(
                id: slice.index,
                start: slice.start,
                isToday: slice.index == pace.todayIndex,
                isFuture: future,
                basePercent: seconds / 86_400 * 100,
                usedPercent: future ? nil : slice.points.map { $0 / fullDayPoints * 100 },
                guidePercent: guidePoints.map { $0 / fullDayPoints * 100 },
                kind: slice.kind
            )
        }
    }

}
