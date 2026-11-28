import Foundation

public struct ScheduleWindow: Equatable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public func contains(_ date: Date) -> Bool { date >= start && date < end }
}

public enum ScheduleEngine {
    /// Every occurrence of the time windows that overlap `[from, to)`.
    /// Windows that touch or overlap are merged, so that 7:00→12:00 followed by
    /// 12:00→19:00 becomes a single block.
    public static func occurrences(week: [DayPlan], from: Date, to: Date,
                                   calendar: Calendar = .autoupdatingCurrent) -> [ScheduleWindow] {
        guard from < to,
              var day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: from)) else {
            return []
        }
        let lastDay = calendar.startOfDay(for: to)
        var raw: [ScheduleWindow] = []

        while day <= lastDay {
            let weekday = calendar.component(.weekday, from: day)
            if let plan = week.first(where: { $0.id == weekday }), plan.enabled {
                for slot in plan.slots where slot.isValid {
                    guard let start = time(slot.start, on: day, calendar),
                          let endDay = slot.crossesMidnight ? calendar.date(byAdding: .day, value: 1, to: day) : day,
                          let end = time(slot.end, on: endDay, calendar),
                          end > start else { continue }
                    if end > from && start < to {
                        raw.append(ScheduleWindow(start: start, end: end))
                    }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return merge(raw)
    }

    /// The (merged) window that contains `date`, if any.
    public static func activeWindow(at date: Date, week: [DayPlan],
                                    calendar: Calendar = .autoupdatingCurrent) -> ScheduleWindow? {
        occurrences(week: week, from: date.addingTimeInterval(-2 * 86_400),
                    to: date.addingTimeInterval(8 * 86_400), calendar: calendar)
            .first { $0.contains(date) }
    }

    /// The next window that starts strictly after `date`.
    public static func nextWindow(after date: Date, week: [DayPlan],
                                  calendar: Calendar = .autoupdatingCurrent) -> ScheduleWindow? {
        occurrences(week: week, from: date, to: date.addingTimeInterval(8 * 86_400), calendar: calendar)
            .first { $0.start > date }
    }

    static func time(_ minutes: Int, on day: Date, _ calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    static func merge(_ windows: [ScheduleWindow]) -> [ScheduleWindow] {
        var result: [ScheduleWindow] = []
        for window in windows.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, window.start <= last.end {
                result[result.count - 1].end = max(last.end, window.end)
            } else {
                result.append(window)
            }
        }
        return result
    }
}

/// Rules that make a block impossible to shorten.
public enum SessionPolicy {
    public static let maxManualMinutes = 7 * 24 * 60

    /// Starts a block, or pushes back the end of the current one.
    /// The end never moves earlier.
    public static func extend(_ session: BlockSession?, until end: Date,
                              config: RempartConfig, now: Date) -> BlockSession {
        if var current = session, current.endDate > now {
            if end > current.endDate { current.endDate = end }
            return current
        }
        return BlockSession(
            startedAt: now,
            endDate: end,
            entries: config.blocklist,
            allowlistMode: config.allowlistMode,
            includeCommonSubdomains: config.includeCommonSubdomains,
            allowLocalNetworks: config.allowLocalNetworks
        )
    }

    /// Applies a new configuration to the current block, only in the
    /// stricter direction:
    /// - blocklist: additions apply right away, removals from the next block;
    /// - allowlist: removals apply right away, additions from the next block.
    public static func merge(_ session: BlockSession, with config: RempartConfig) -> BlockSession {
        guard session.allowlistMode == config.allowlistMode else { return session }
        var merged = session
        if session.allowlistMode {
            let kept = Set(config.blocklist)
            merged.entries = session.entries.filter { kept.contains($0) }
            if !config.allowLocalNetworks { merged.allowLocalNetworks = false }
        } else {
            var seen = Set(session.entries)
            merged.entries = session.entries + config.blocklist.filter { seen.insert($0).inserted }
            if config.includeCommonSubdomains { merged.includeCommonSubdomains = true }
        }
        return merged
    }
}
