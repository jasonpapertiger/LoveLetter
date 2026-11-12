import Foundation

/// A message written now and sent later. Gmail's API has no scheduled send, so these wait here (saved to disk) and
/// go out while the app is running, or at the next launch if their time passed while it was closed.
struct ScheduledSend: Codable, Identifiable, Equatable {
    let id: String
    var sendAt: Date
    let accountEmail: String
    /// The thread it answers, or `Composer.newMessageKey`.
    let threadKey: String
    let mode: Composer.Mode
    let subject: String
    let toText: String
    let ccText: String
    let body: RichText
    let quotedText: String?
    let inReplyTo: String?
    let references: String?
    let attachmentPaths: [String]
    var targetMessageId: String?

    var isNewMessage: Bool { mode == .new }
    /// Its card in the Scheduled mailbox.
    var cardThreadId: String { ScheduleBook.cardPrefix + id }
}

/// The scheduled messages, oldest first, and which are due.
struct ScheduleBook: Codable, Equatable {
    static let cardPrefix = "scheduled-"
    static let label = "SCHEDULED"

    private(set) var items: [ScheduledSend] = []

    mutating func add(_ item: ScheduledSend) {
        items.removeAll { $0.id == item.id }
        items.append(item)
        items.sort { $0.sendAt < $1.sendAt }
    }

    @discardableResult
    mutating func remove(_ id: String) -> ScheduledSend? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    func item(_ id: String) -> ScheduledSend? { items.first { $0.id == id } }

    /// Everything whose time has come (including ones missed while the app was closed).
    func due(at now: Date) -> [ScheduledSend] { items.filter { $0.sendAt <= now } }

    var next: Date? { items.first?.sendAt }

    // MARK: Saving

    /// Where it's saved; nil keeps it in memory only (tests, stress mode).
    nonisolated(unsafe) static var fileURL: URL? = LaunchMode.current.inMemory ? nil :
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Scheduled.json")

    static func load() -> ScheduleBook {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let book = try? JSONDecoder().decode(ScheduleBook.self, from: data) else { return ScheduleBook() }
        return book
    }

    func save() {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// When to send later: the presets, and the quiet hours when a send might land on someone's evening or night.
enum SendTime {
    static let morningHour = 8
    /// 9 pm to 7 am.
    static let quietStart = 21
    static let quietEnd = 7

    struct Preset: Equatable {
        let title: String
        let date: Date
    }

    /// The next 8:00 AM (today if it's still before 8).
    static func nextMorning(after now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: now) ?? now
        return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }

    /// "Tomorrow morning, 8:00 AM" (or "This morning" before 8), and "Monday, 8:00 AM" when that's a different day.
    static func presets(now: Date, calendar: Calendar = .current) -> [Preset] {
        let morning = nextMorning(after: now, calendar: calendar)
        let first = Preset(title: calendar.isDate(morning, inSameDayAs: now) ? "This morning, 8:00 AM"
                                                                           : "Tomorrow morning, 8:00 AM",
                           date: morning)
        var monday = DateComponents()
        monday.weekday = 2
        monday.hour = morningHour
        guard let nextMonday = calendar.nextDate(after: now, matching: monday, matchingPolicy: .nextTime),
              !calendar.isDate(nextMonday, inSameDayAs: morning) else { return [first] }
        return [first, Preset(title: "Monday, 8:00 AM", date: nextMonday)]
    }

    /// Late at night or early in the morning: worth offering "Send at 8:00 AM?".
    static func isQuietHours(_ now: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: now)
        return hour >= quietStart || hour < quietEnd
    }

    /// "Tomorrow, 8:00 AM", "Mon, Nov 16, 8:00 AM".
    static func describe(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "Today, \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow, \(time)"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + ", " + time
    }
}
