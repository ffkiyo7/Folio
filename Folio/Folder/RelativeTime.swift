import Foundation

/// Times in the files list: 刚刚, 15 分钟, 1 小时, 9:40, 昨天, 周二, 10月18日, 2024/3/2.
enum RelativeTime {
    private static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    static func string(for date: Date, now: Date = .now) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟" }
        if seconds < 7200 { return "1 小时" }

        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
        if cal.isDate(date, inSameDayAs: now) {
            return String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0)
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: yesterday) {
            return "昨天"
        }
        let startOfToday = cal.startOfDay(for: now)
        if let weekAgo = cal.date(byAdding: .day, value: -6, to: startOfToday), date >= weekAgo {
            return weekdays[(c.weekday ?? 1) - 1]
        }
        if cal.component(.year, from: now) == c.year {
            return "\(c.month ?? 1)月\(c.day ?? 1)日"
        }
        return "\(c.year ?? 0)/\(c.month ?? 1)/\(c.day ?? 1)"
    }
}
