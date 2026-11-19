import Foundation

/// Groups a list by date, newest first, for List layout's quiet section names: Today, Yesterday, Earlier this week,
/// Earlier this month, then month names ("August"), with the year once it isn't this year ("August 2025").
enum DateGroups {
    static func label(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if calendar.isDateInYesterday(date) || isYesterday(date, now: now, calendar: calendar) { return "Yesterday" }
        if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear), date < now { return "Earlier this week" }
        if calendar.isDate(date, equalTo: now, toGranularity: .month), date < now { return "Earlier this month" }
        let month = DateFormatter()
        month.calendar = calendar
        month.locale = calendar.locale ?? .current
        month.setLocalizedDateFormatFromTemplate(calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMMM" : "MMMM y")
        return month.string(from: date)
    }

    private static func isYesterday(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else { return false }
        return calendar.isDate(date, inSameDayAs: yesterday)
    }

    /// The heading to show before each item that starts a new group (by key). The very first group gets none when
    /// it's Today: the newest mail needs no label.
    static func headings<Item>(_ items: [Item], key: (Item) -> String, date: (Item) -> Date,
                               now: Date = Date(), calendar: Calendar = .current) -> [String: String] {
        var result: [String: String] = [:]
        var previous: String?
        for (index, item) in items.enumerated() {
            let label = self.label(for: date(item), now: now, calendar: calendar)
            if label != previous, !(index == 0 && label == "Today") { result[key(item)] = label }
            previous = label
        }
        return result
    }
}
