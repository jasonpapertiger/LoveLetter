import SwiftData
import XCTest
@testable import LoveLetter

/// The Assistant page (made-up threads; a fake model stands in for Apple's).
final class AssistantTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()
    /// Friday, 20 November 2026, 10:00.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 10))! }

    private func thread(_ key: String, hoursAgo: Double, sender: String = "Ana Ruiz", subject: String = "Hello",
                        snippet: String = "", lastFromMe: Bool = false) -> Assistant.Thread {
        Assistant.Thread(key: key, historyId: "1", sender: sender, subject: subject, snippet: snippet,
                         date: now.addingTimeInterval(-hoursAgo * 3600), lastFromMe: lastFromMe, isUnread: true)
    }

    private func day(_ d: Int, _ hour: Int? = nil) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: hour ?? 0))!
    }

    func testPageLaysOutTodayTomorrowAndUpcoming() {
        let threads = [thread("a", hoursAgo: 1), thread("b", hoursAgo: 2), thread("c", hoursAgo: 3, lastFromMe: true),
                       thread("d", hoursAgo: 5), thread("old", hoursAgo: 30), thread("e", hoursAgo: 4)]
        let digests: [String: Assistant.Digest] = [
            "a": .init(phrase: "Ana — can we move Friday", kind: .needsReply, items: [.init(phrase: "Ana — call", day: day(21, 14), hasTime: true)], byModel: true),
            "b": .init(phrase: "Theo — notes from today", kind: .fromPerson, items: [], byModel: true),
            "c": .init(phrase: "Sam — answered already", kind: .needsReply, items: [], byModel: true),
            "d": .init(phrase: "Juniper — order shipped", kind: .receipt,
                       items: [.init(phrase: "Juniper — delivery", day: day(20), hasTime: false)], byModel: true),
            "old": .init(phrase: "Lena — specimens", kind: .fromPerson,
                         items: [.init(phrase: "Lena — review due", day: day(27), hasTime: false),
                                 .init(phrase: "Too far", day: day(30) + 86_400 * 10, hasTime: false)], byModel: true),
            // "e" isn't worked out yet: it doesn't show.
        ]
        let page = Assistant.page(threads: threads, digests: digests, now: now, calendar: calendar)
        XCTAssertEqual(page.today.map(\.kind), [.needsReply, .fromPerson, .receipt], "in order; empty kinds left out")
        XCTAssertEqual(page.today[0].entries.map(\.key), ["a"], "a thread I answered last doesn't need a reply")
        XCTAssertFalse(page.today.flatMap(\.entries).contains { $0.key == "old" }, "TODAY is the last 24 hours")
        XCTAssertEqual(page.todayItems.map(\.phrase), ["Juniper — delivery"])
        XCTAssertEqual(page.tomorrow.map(\.phrase), ["Ana — call"])
        XCTAssertEqual(page.upcoming.map(\.phrase), ["Lena — review due"], "two weeks ahead, no further")
    }

    func testPlainRules() {
        XCTAssertEqual(Assistant.fallbackPhrase(thread("x", hoursAgo: 1, sender: "Antonella Russo", subject: "Re: Website feedback, second round of notes")),
                       "Antonella — Website feedback, second round of notes")
        XCTAssertEqual(Assistant.firstName("Juniper Books"), "Juniper Books", "companies keep their name")
        XCTAssertEqual(Assistant.fallbackKind(thread("r", hoursAgo: 1, subject: "Your order has shipped")), .receipt)
        XCTAssertEqual(Assistant.fallbackKind(thread("q", hoursAgo: 1, snippet: "Could you send the file?")), .needsReply)
        XCTAssertEqual(Assistant.fallbackKind(thread("n", hoursAgo: 1, subject: "Weekly digest, issue 42")), .update)
        XCTAssertEqual(Assistant.fallbackKind(thread("p", hoursAgo: 1, snippet: "Lovely to see you.")), .fromPerson)
        let dated = Assistant.fallbackItems(thread("t", hoursAgo: 1, snippet: "The walkthrough is on November 24, 2026 at 2:00 PM."),
                                            phrase: "Ana — walkthrough", now: now, calendar: calendar)
        XCTAssertEqual(dated.count, 1)
        XCTAssertTrue(dated.first?.hasTime ?? false)
        XCTAssertTrue(Assistant.fallbackItems(thread("p", hoursAgo: 1, snippet: "Back in March 2025 we met."), phrase: "x",
                                              now: now, calendar: calendar).isEmpty, "past dates aren't plans")
    }

    func testModelOutputIsCheckedBeforeUse() {
        XCTAssertEqual(AppleAssistantModel.clean("\"Antonella - website feedback delayed.\""), "Antonella — website feedback delayed")
        XCTAssertNil(AppleAssistantModel.clean("Hi"), "too short")
        XCTAssertNil(AppleAssistantModel.clean(String(repeating: "word ", count: 14)), "too long")
        let parsed = AppleAssistantModel.parse(day: "2026-11-24", time: "14:30", calendar: calendar)
        XCTAssertEqual(parsed, calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 14, minute: 30)))
        XCTAssertNotNil(AppleAssistantModel.parse(day: "2026-11-24", time: "", calendar: calendar))
        XCTAssertNil(AppleAssistantModel.parse(day: "next week", time: "", calendar: calendar))
    }

    func testSearchRanksByTheQuestionsWords() {
        let threads = [thread("1", hoursAgo: 1, sender: "Antonella Russo", subject: "Deadline for the homepage"),
                       thread("2", hoursAgo: 2, sender: "Theo Park", subject: "Deadline moved"),
                       thread("3", hoursAgo: 3, sender: "Antonella Russo", subject: "Lunch")]
        XCTAssertEqual(Assistant.keywords("What did Antonella say about the deadline?"), ["antonella", "deadline"])
        XCTAssertEqual(Assistant.search("what did Antonella say about the deadline", in: threads).map(\.key), ["1", "3", "2"])
        XCTAssertTrue(Assistant.search("what about it", in: threads).isEmpty)
    }

    func testCacheKeepsDigestsUntilTheThreadChanges() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AssistantCacheTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = thread("k", hoursAgo: 1)
        let digest = Assistant.Digest(phrase: "Ana — hello", kind: .fromPerson, items: [], byModel: true)
        await AssistantCache(directory: directory).save(digest, for: original, account: "me@example.com")
        let reopened = AssistantCache(directory: directory)   // a relaunch
        let found = await reopened.digests(for: [original], account: "me@example.com")
        XCTAssertEqual(found["k"], digest)
        let changed = Assistant.Thread(key: "k", historyId: "2", sender: "Ana Ruiz", subject: "Hello", snippet: "",
                                       date: original.date, lastFromMe: false, isUnread: true)
        let stale = await reopened.digests(for: [changed], account: "me@example.com")
        XCTAssertNil(stale["k"], "a thread that changed is worked out again")
    }
}

/// A stand-in for Apple's model: counts its calls, writes predictable digests and answers.
final class FakeAssistantModel: AssistantModel, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    var digestCalls: Int { lock.withLock { calls } }
    var isAvailable = true

    func digest(_ thread: Assistant.Thread, now: Date) async -> Assistant.Digest? {
        lock.withLock { calls += 1 }
        return Assistant.Digest(phrase: "\(Assistant.firstName(thread.sender)) — summary", kind: .fromPerson, items: [], byModel: true)
    }

    func answer(_ question: String, from threads: [Assistant.Thread], now: Date) async -> String? {
        "From \(threads.count) emails."
    }
}

/// In the app: the Assistant fills in from the shown account's Inbox, keeps its work, opens entries and answers.
@MainActor
final class AssistantFlowTests: XCTestCase {
    func testAssistantFillsInOpensAndAnswers() async throws {
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        defer { model.stopBackgroundWork() }
        let fake = FakeAssistantModel()
        model.assistantModel = fake
        model.assistantCache = AssistantCache(directory: nil)
        model.setAssistantEngine(.apple)
        model.openAssistant()
        XCTAssertTrue(model.isAssistantOpen)
        XCTAssertFalse(model.assistantThreads.isEmpty, "demo Inbox mail from the last two weeks")
        for _ in 0..<100 where model.assistantWorking || model.assistantDigests.count < model.assistantThreads.count {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.assistantDigests.count, model.assistantThreads.count)
        XCTAssertFalse(model.assistantThreads.contains { model.isPitch($0.key) }, "pitches are left out")
        let calls = fake.digestCalls
        model.loadAssistant()   // reopening: everything's kept
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(fake.digestCalls, calls)

        model.askAssistant("Mara dinner")
        XCTAssertFalse(model.assistantResults.isEmpty)
        for _ in 0..<50 where model.assistantAnswer == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(model.assistantAnswer)
        model.clearAssistantQuestion()
        XCTAssertNil(model.assistantAnswer)

        let key = try XCTUnwrap(model.assistantThreads.first?.key)
        model.openAssistantEntry(key)
        XCTAssertEqual(model.selection?.labelId, "INBOX")
        XCTAssertEqual(model.selectedThreadKey, key)
        // Selecting mailboxes started refreshes: let them finish while the store is still here.
        try await Task.sleep(for: .milliseconds(300))
        withExtendedLifetime(container) {}
    }
}

/// Claude's part, with a stand-in runner (nothing is sent anywhere).
final class StubClaude: ClaudeRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var prompts: [String] = []
    var calls: [String] { lock.withLock { prompts } }
    var available = true

    func run(prompt: String, system: String, schema: String?) async -> ClaudeResult {
        lock.withLock { prompts.append(prompt) }
        guard available else { return .unavailable("Not signed in") }
        if schema == nil { return .ok("Antonella moved the launch to Friday.") }
        // Every thread id in the prompt, with an action phrase.
        let ids = prompt.components(separatedBy: "(id ").dropFirst().compactMap { $0.components(separatedBy: ")").first }
        let threads = ids.map { #"{"id":"\#($0)","phrase":"Ana — confirm the new date","kind":"needsReply","items":[]}"# }
        return .ok(#"{"threads":["# + threads.joined(separator: ",") + "]}")
    }
}

final class ClaudeAssistantTests: XCTestCase {
    func testRunsWithNoToolsNoServersAndNothingSaved() {
        let arguments = ClaudeRunner.arguments(system: "S", schema: "{}")
        XCTAssertEqual(arguments.first, "-p")
        XCTAssertTrue(arguments.contains("--no-session-persistence"))
        XCTAssertTrue(arguments.contains("--strict-mcp-config"))
        let tools = try? XCTUnwrap(arguments.firstIndex(of: "--tools"))
        XCTAssertEqual(tools.map { arguments[$0 + 1] }, "", "every tool off")
        XCTAssertEqual(arguments[arguments.firstIndex(of: "--mcp-config")! + 1], #"{"mcpServers":{}}"#)
        XCTAssertFalse(arguments.contains { $0.contains("dangerously") })
    }

    func testReadsClaudesOutput() {
        XCTAssertEqual(ClaudeRunner.answer(fromOutput: Data(#"{"is_error":false,"result":"x","structured_output":{"a":1}}"#.utf8)), .ok(#"{"a":1}"#))
        XCTAssertEqual(ClaudeRunner.answer(fromOutput: Data(#"{"is_error":false,"result":"Hello"}"#.utf8)), .ok("Hello"))
        if case .unavailable = ClaudeRunner.answer(fromOutput: Data(#"{"is_error":true,"result":"Failed to authenticate"}"#.utf8)) {} else {
            XCTFail("an error is unavailable")
        }
        if case .unavailable = ClaudeRunner.answer(fromOutput: Data("not json".utf8)) {} else { XCTFail() }
    }

    func testThreadTextNewestFirstAndCapped() {
        let older = ThreadMessage(id: "1", from: "Ana", to: "me", date: Date(timeIntervalSince1970: 1_000), bodyText: "First note.")
        let newer = ThreadMessage(id: "2", from: "Ana", to: "me", date: Date(timeIntervalSince1970: 2_000),
                                  bodyText: Array(repeating: "word", count: 30).joined(separator: " "))
        let text = ClaudeAssistant.text(of: [older, newer], limit: 20)
        XCTAssertTrue(text.hasPrefix("From: Ana"), "the newest message first")
        XCTAssertFalse(text.contains("First note."), "past the word limit, earlier messages are left out")
        XCTAssertTrue(text.contains("…"))
    }

    /// In the app: Claude works in batches; when it can't be reached, Apple stands in with a quiet note and the
    /// setting stays; each engine keeps its own cache.
    @MainActor
    func testClaudeBatchesAndFallsBack() async throws {
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        defer { model.stopBackgroundWork() }
        let stub = StubClaude()
        model.claudeAssistant = ClaudeAssistant(runner: stub)
        model.assistantModel = FakeAssistantModel()
        model.assistantCache = AssistantCache(directory: nil)
        XCTAssertEqual(model.assistantEngine, .claude, "Claude unless changed")
        model.openAssistant()
        for _ in 0..<150 where model.assistantWorking || model.assistantDigests.count < model.assistantThreads.count {
            try await Task.sleep(for: .milliseconds(20))
        }
        let count = model.assistantThreads.count
        let rest = max(0, count - ClaudeAssistant.firstBatchSize)
        XCTAssertEqual(stub.calls.count, 1 + (rest + ClaudeAssistant.batchSize - 1) / ClaudeAssistant.batchSize,
                       "a few calls, not one per email (a smaller first one)")
        XCTAssertTrue(model.assistantDigests.values.allSatisfy { $0.phrase == "Ana — confirm the new date" })
        XCTAssertNil(model.assistantNote)
        XCTAssertTrue(stub.calls.first?.contains("From:") ?? false, "each thread's text is sent")

        // Apple: its own cache, so nothing of Claude's wording shows; switching back is instant.
        model.setAssistantEngine(.apple)
        for _ in 0..<150 where model.assistantWorking || model.assistantDigests.count < count { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(model.assistantDigests.values.allSatisfy { $0.phrase.hasSuffix("— summary") })
        let callsBefore = stub.calls.count
        model.setAssistantEngine(.claude)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(stub.calls.count, callsBefore, "Claude's work was kept")

        // Claude unavailable: Apple stands in for new work, with a note; the setting stays Claude.
        stub.available = false
        model.askAssistant("Mara dinner")
        for _ in 0..<100 where model.assistantAsking { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(model.assistantNote)
        XCTAssertEqual(model.assistantEngine, .claude)
        XCTAssertNotNil(model.assistantAnswer, "Apple answered instead")
        try await Task.sleep(for: .milliseconds(300))
        withExtendedLifetime(container) {}
    }
}
