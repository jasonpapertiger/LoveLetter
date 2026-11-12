import SwiftData
import XCTest
@testable import LoveLetter

/// Send later: the presets and quiet hours, the book, and the model flow (schedule, edit, cancel, deliver).
@MainActor
final class ScheduleTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testNextMorningAndPresets() {
        // Thursday Nov 12 2026, 10 pm: tomorrow (Friday) 8:00, then Monday 8:00.
        let late = date(2026, 11, 12, 22)
        XCTAssertEqual(SendTime.nextMorning(after: late, calendar: calendar), date(2026, 11, 13, 8))
        let presets = SendTime.presets(now: late, calendar: calendar)
        XCTAssertEqual(presets.map(\.title), ["Tomorrow morning, 8:00 AM", "Monday, 8:00 AM"])
        XCTAssertEqual(presets.last?.date, date(2026, 11, 16, 8))
        // 5 am: this morning. Sunday night: tomorrow is Monday, so no separate Monday preset.
        XCTAssertEqual(SendTime.presets(now: date(2026, 11, 12, 5), calendar: calendar).first?.title, "This morning, 8:00 AM")
        XCTAssertEqual(SendTime.presets(now: date(2026, 11, 15, 23), calendar: calendar).count, 1)
    }

    func testQuietHours() {
        XCTAssertTrue(SendTime.isQuietHours(date(2026, 11, 12, 21, 5), calendar: calendar))
        XCTAssertTrue(SendTime.isQuietHours(date(2026, 11, 12, 6, 59), calendar: calendar))
        XCTAssertFalse(SendTime.isQuietHours(date(2026, 11, 12, 7), calendar: calendar))
        XCTAssertFalse(SendTime.isQuietHours(date(2026, 11, 12, 20, 59), calendar: calendar))
    }

    func testBookOrdersAndFindsDue() throws {
        func item(_ id: String, _ at: Date) -> ScheduledSend {
            ScheduledSend(id: id, sendAt: at, accountEmail: "a@x.com", threadKey: "k", mode: .reply, subject: "s",
                          toText: "b@x.com", ccText: "", body: RichText(), quotedText: nil, inReplyTo: nil,
                          references: nil, attachmentPaths: [], targetMessageId: nil)
        }
        var book = ScheduleBook()
        book.add(item("late", date(2026, 11, 14, 8)))
        book.add(item("soon", date(2026, 11, 13, 8)))
        XCTAssertEqual(book.items.map(\.id), ["soon", "late"])
        XCTAssertEqual(book.next, date(2026, 11, 13, 8))
        XCTAssertEqual(book.due(at: date(2026, 11, 13, 9)).map(\.id), ["soon"])
        // Missed while closed: everything past is due.
        XCTAssertEqual(book.due(at: date(2026, 12, 1, 0)).count, 2)
        let decoded = try JSONDecoder().decode(ScheduleBook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(decoded, book)
        XCTAssertEqual(book.remove("soon")?.id, "soon")
        XCTAssertEqual(book.items.map(\.id), ["late"])
    }

    // MARK: Model

    private var container: ModelContainer!
    private var model: AppModel!

    override func setUp() async throws {
        container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        model = AppModel(container: container)
    }

    override func tearDown() async throws {
        model = nil
        container = nil
    }

    private func thread(_ key: String) -> MailThread? {
        try? container.mainContext.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first
    }

    func testScheduleThenDeliverWhenDue() async {
        let key = MailThread.key(DemoData.personal, "demo-1")
        model.showThread(key)
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "See you Sunday.")]))
        let when = Date().addingTimeInterval(3600)
        model.scheduleComposer(at: when)
        XCTAssertNil(model.composer)
        guard let item = model.scheduleBook.items.first else { return XCTFail("scheduled") }
        let card = MailThread.key(DemoData.personal, item.cardThreadId)
        XCTAssertEqual(thread(card)?.labelIds, [ScheduleBook.label])
        let before = thread(key)?.messageCount ?? 0

        await model.sendDueScheduled(now: Date())
        XCTAssertEqual(model.scheduleBook.items.count, 1, "not yet")

        await model.sendDueScheduled(now: when.addingTimeInterval(1))
        XCTAssertTrue(model.scheduleBook.items.isEmpty)
        XCTAssertNil(thread(card))
        XCTAssertEqual(thread(key)?.messageCount, before + 1)
        XCTAssertEqual(thread(key)?.lastFromMe, true)
    }

    func testEditAndCancel() {
        let key = MailThread.key(DemoData.personal, "demo-1")
        model.showThread(key)
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "Draft one.")]))
        model.scheduleComposer(at: Date().addingTimeInterval(3600))
        guard let first = model.scheduleBook.items.first else { return XCTFail("scheduled") }
        model.showThread(MailThread.key(DemoData.personal, first.cardThreadId))
        XCTAssertEqual(model.openThread?.messages.count, 1)

        model.editScheduled(first.id)
        XCTAssertTrue(model.scheduleBook.items.isEmpty)
        XCTAssertEqual(model.composer?.body.plainText, "Draft one.")
        XCTAssertEqual(model.openThread?.key, key)

        model.scheduleComposer(at: Date().addingTimeInterval(7200))
        guard let second = model.scheduleBook.items.first else { return XCTFail("rescheduled") }
        model.cancelScheduled(second.id)
        XCTAssertTrue(model.scheduleBook.items.isEmpty)
        XCTAssertNil(thread(MailThread.key(DemoData.personal, second.cardThreadId)))
    }
}
