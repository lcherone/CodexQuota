import Charts
import CodexQuotaCore
import SwiftUI

struct DailyBudgetChartView: View {
    var pace: PaceReport
    @Environment(\.colorScheme) private var scheme

    private var days: [BudgetGuideDay] { DailyBudgetGuide(pace: pace).days }
    private var barWidth: CGFloat { days.count > 6 ? 18 : 30 }
    private var upperBound: Double {
        let highest = days.compactMap { $0.guidePercent ?? $0.usedPercent }.max() ?? 100
        return max(130, highest * 1.15 + 5)
    }

    var body: some View {
        let palette = Palette.current(scheme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                legend("Used", color: palette.ink)
                legend("Base", color: palette.secondary.opacity(0.5))
                legend("Unused Buffer", color: palette.accent)
            }
            .font(.system(size: 11))
            .foregroundStyle(palette.secondary)

            Chart {
                ForEach(days) { day in
                    if let guide = day.guidePercent {
                        BarMark(x: .value("Day", day.id),
                                yStart: .value("Start", 0),
                                yEnd: .value("Base", min(day.basePercent, guide)), width: .fixed(barWidth))
                            .foregroundStyle(palette.secondary.opacity(0.3))
                            .accessibilityLabel("\(LondonClock.dayLabel(day.start)), remaining allowance guide")
                            .accessibilityValue("\(figure(day)), of a full day's budget")
                        if guide > day.basePercent {
                            BarMark(x: .value("Day", day.id),
                                    yStart: .value("Base", day.basePercent),
                                    yEnd: .value("Guide", guide), width: .fixed(barWidth))
                                .foregroundStyle(palette.accent)
                                .accessibilityHidden(true)
                        }
                    } else if let used = day.usedPercent {
                        BarMark(x: .value("Day", day.id), y: .value("Used", used), width: .fixed(barWidth))
                            .foregroundStyle(palette.ink)
                            .cornerRadius(2)
                            .accessibilityLabel("\(LondonClock.dayLabel(day.start)), \(day.isToday ? "today" : "recorded usage")")
                            .accessibilityValue("\(figure(day)), of a full day's budget")
                    }
                    PointMark(x: .value("Day", day.id), y: .value("Label", day.guidePercent ?? day.usedPercent ?? 0))
                        .symbolSize(0)
                        .annotation(position: .top, spacing: 4) {
                            Text(figure(day))
                                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(palette.ink)
                                .help(description(day))
                        }
                        .accessibilityHidden(true)
                }
                RuleMark(y: .value("Full-day budget", 100))
                    .foregroundStyle(palette.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .accessibilityHidden(true)
            }
            .chartXScale(domain: Double(days.first?.id ?? 0) - 0.5 ... Double(days.last?.id ?? 0) + 0.5)
            .chartYScale(domain: 0 ... upperBound)
            .chartXAxis {
                AxisMarks(values: days.map(\.id)) { value in
                    if let id = value.as(Int.self), let day = days.first(where: { $0.id == id }) {
                        AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled) {
                            VStack(spacing: 1) {
                                Text(weekday(day.start))
                                Text("\(LondonClock.calendar().component(.day, from: day.start))")
                                Text(day.isToday ? "Today" : " ").font(.system(size: 9))
                            }
                            .font(.system(size: 11, weight: day.isToday ? .semibold : .regular))
                            .foregroundStyle(day.isToday ? palette.ink : palette.secondary)
                            .fixedSize()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: [100]) { _ in
                    AxisValueLabel { Text("100%").font(.system(size: 10)).foregroundStyle(palette.secondary) }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        let plot = geometry[frame]
                        ForEach(days.filter(\.isFuture)) { day in
                            if let guide = day.guidePercent,
                               let x = proxy.position(forX: day.id),
                               let top = proxy.position(forY: guide),
                               let bottom = proxy.position(forY: 0) {
                                RoundedRectangle(cornerRadius: 2)
                                    .stroke(palette.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                    .frame(width: barWidth, height: max(1, bottom - top))
                                    .position(x: plot.minX + x, y: plot.minY + (top + bottom) / 2)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
            }
            .frame(height: 166)
            .accessibilityLabel("Daily usage and remaining allowance guide")
            .help("Dashed bars distribute the remaining weekly allowance over future hours. They include today's unused share and earlier surplus or overspend, and update with each reading. They are a pacing guide, not an additional limit.")

            Text("100% = full day · Resets \(LondonClock.resetLine(pace.reset))")
                .font(.system(size: 10)).foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, PanelMetrics.horizontalPadding)
        .padding(.vertical, 8)
    }

    private func legend(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(title)
        }
    }

    private func figure(_ day: BudgetGuideDay) -> String {
        guard let value = day.guidePercent ?? day.usedPercent else { return "—" }
        let digits = abs(day.basePercent - 100) < 0.01 || abs(value - value.rounded()) < 0.01 ? 0 : 1
        let number = value.formatted(.number.precision(.fractionLength(digits)))
        let prefix = !day.isFuture && day.kind == .partial ? "≥" : (!day.isFuture && day.kind == .estimated ? "~" : "")
        return "\(prefix)\(number)%"
    }

    private func weekday(_ date: Date) -> String {
        let calendar = LondonClock.calendar()
        let name = calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
        return days.count > 6 ? String(name.prefix(2)) : name
    }

    private func description(_ day: BudgetGuideDay) -> String {
        let kind = day.isFuture ? "Remaining allowance guide" : "Recorded usage"
        return "\(LondonClock.dayLabel(day.start)): \(figure(day)) of a full day's budget. \(kind)."
    }
}
