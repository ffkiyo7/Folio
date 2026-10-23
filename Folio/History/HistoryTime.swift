import Foundation

/// Times in the timeline (Timeline board): relative for commits ("2 小时前", "昨天", "周二"), clock times for
/// snapshots ("今天 11:05", "昨天 18:22").
nonisolated enum HistoryTime {
    private static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    static func relative(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if calendar.isDate(date, inSameDayAs: now) || seconds < 6 * 3600 { return "\(Int(seconds / 3600)) 小时前" }
        return day(date, now: now, calendar: calendar)
    }

    static func clock(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let time = String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0)
        if calendar.isDate(date, inSameDayAs: now) { return "今天 " + time }
        return day(date, now: now, calendar: calendar) + " " + time
    }

    private static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天"
        }
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)), date >= weekAgo {
            return weekdays[(c.weekday ?? 1) - 1]
        }
        if calendar.component(.year, from: now) == c.year { return "\(c.month ?? 1)月\(c.day ?? 1)日" }
        return "\(c.year ?? 0)/\(c.month ?? 1)/\(c.day ?? 1)"
    }
}
