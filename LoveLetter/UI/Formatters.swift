import Foundation

enum MailDateText {
    private static let time: DateFormatter = {
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f
    }()
    private static let monthDay: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("MMM d"); return f
    }()
    private static let full: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .none; return f
    }()

    /// Today: "3:42 PM". This year: "Nov 3". Older: "3/4/24".
    static func short(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return time.string(from: date) }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) { return monthDay.string(from: date) }
        return full.string(from: date)
    }
}

extension MailDateText {
    private static let readingFormatter: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE MMM d jmm"); return f
    }()

    /// Reading pane header: "Today, 3:42 PM", or "Tue, Nov 3, 3:42 PM".
    static func reading(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today, " + time.string(from: date) }
        return readingFormatter.string(from: date)
    }
}

extension MailDateText {
    private static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter(); f.countStyle = .file; f.allowedUnits = [.useKB, .useMB, .useGB]; return f
    }()

    /// "22 KB"
    static func fileSize(_ size: Int) -> String { bytes.string(fromByteCount: Int64(size)) }
}
