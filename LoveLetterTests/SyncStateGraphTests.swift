import SwiftData
import XCTest
@testable import LoveLetter

// The sync state graph: one conversation's state (read or unread, and where it lives) and every action that moves
// it, checked against a stand-in Gmail that follows Gmail's rules. For each edge the cache must show the change at
// once, Gmail must end up the same, a sync afterwards must agree, the Inbox count must match the list, and offline
// (Gmail refusing) must put everything back. A walk over every path of up to three actions catches the bugs that
// only show up in a sequence.

/// Where a conversation lives, read from its labels.
enum MailPlace: String, CaseIterable, Sendable {
    case inbox, archived, trash, spam, gone

    static func of(_ labels: Set<String>?) -> MailPlace? {
        guard let labels else { return .gone }
        switch (labels.contains("TRASH"), labels.contains("SPAM")) {
        case (true, true): return nil          // in two places at once: always a bug
        case (true, false): return .trash
        case (false, true): return .spam
        default: return labels.contains("INBOX") ? .inbox : .archived
        }
    }
}

struct MailState: Hashable, CustomStringConvertible, Sendable {
    var place: MailPlace
    var unread: Bool
    var description: String { "\(unread ? "unread" : "read") in \(place.rawValue)" }

    var labels: Set<String> {
        var labels: Set<String> = []
        switch place {
        case .inbox: labels.insert("INBOX")
        case .trash: labels.insert("TRASH")
        case .spam: labels.insert("SPAM")
        case .archived, .gone: break
        }
        if unread { labels.insert("UNREAD") }
        return labels
    }
}

/// What a person can do to one conversation.
enum MailAction: String, CaseIterable, Sendable {
    /// E (or a swipe right): archive, back to Inbox, restore, or not spam, depending on where it is.
    case e
    /// # (or a swipe left): to Trash, or (from Trash or Spam) delete for good after the confirmation.
    case delete
    /// Mark Spam (⌘!): to Spam, or Not Spam when it's there.
    case spam
    case markRead, markUnread

    /// The graph's edges: what Gmail would show afterwards. This is written from Gmail's behavior, not from the
    /// app's code, so the two can disagree.
    func apply(_ state: MailState) -> MailState? {
        guard state.place != .gone else { return nil }
        var next = state
        switch self {
        case .markRead:
            guard state.unread else { return nil }
            next.unread = false
        case .markUnread:
            guard !state.unread else { return nil }
            next.unread = true
        case .e:
            next.place = state.place == .inbox ? .archived : .inbox
        case .delete:
            next.place = (state.place == .trash || state.place == .spam) ? .gone : .trash
            if next.place == .gone { next.unread = false }
        case .spam:
            next.place = state.place == .spam ? .inbox : .spam
        }
        return next
    }
}

/// A Gmail stand-in for one account, following Gmail's rules: labels change only by modify, trash adds TRASH and
/// takes the thread out of the Inbox, untrash takes TRASH off (and doesn't put it back in the Inbox), delete
/// removes it. Every change moves the history id. Offline, everything throws and nothing changes.
final class FakeGmailServer: GmailThreadSource, GmailThreadWriter, @unchecked Sendable {
    private let lock = NSLock()
    private var threads: [String: Set<String>] = [:]
    private var history = 1
    private var historyIds: [String: Int] = [:]
    private(set) var writes: [String] = []
    var offline = false

    struct Offline: Error {}

    func put(_ id: String, labels: Set<String>) {
        lock.withLock { threads[id] = labels; history += 1; historyIds[id] = history }
    }
    func labels(_ id: String) -> Set<String>? { lock.withLock { threads[id] } }
    var writeCount: Int { lock.withLock { writes.count } }

    private func change(_ id: String, _ name: String, _ body: (inout Set<String>?) -> Void) throws {
        try lock.withLock {
            if offline { throw Offline() }
            writes.append("\(name) \(id)")
            var labels = threads[id]
            body(&labels)
            threads[id] = labels
            history += 1
            historyIds[id] = history
        }
    }

    // Writing
    func modifyThread(id: String, add: [String], remove: [String]) async throws {
        try change(id, "modify +\(add) -\(remove)") { labels in
            guard var current = labels else { return }
            current.formUnion(add); current.subtract(remove); labels = current
        }
    }
    func trashThread(id: String) async throws {
        try change(id, "trash") { labels in labels?.insert("TRASH"); labels?.remove("INBOX") }
    }
    func untrashThread(id: String) async throws {
        try change(id, "untrash") { labels in labels?.remove("TRASH") }
    }
    func deleteThread(id: String) async throws {
        try change(id, "delete") { labels in labels = nil }
    }
    func label(id: String) async throws -> GmailLabel {
        try lock.withLock {
            if offline { throw Offline() }
            let unread = threads.values.filter { $0.contains(id) && $0.contains("UNREAD") }.count
            return GmailLabel(id: id, name: id, type: "system", threadsUnread: unread)
        }
    }

    // Reading (what a sync sees)
    func listThreads(labelIds: [String], query: String?, pageToken: String?, maxResults: Int) async throws -> GmailThreadList {
        let refs: String = try lock.withLock {
            if offline { throw Offline() }
            return threads.filter { labelIds.allSatisfy($0.value.contains) }.keys.sorted()
                .map { #"{"id":"\#($0)","historyId":"\#(historyIds[$0] ?? 1)"}"# }.joined(separator: ",")
        }
        return try JSONDecoder().decode(GmailThreadList.self, from: Data(#"{"threads":[\#(refs)]}"#.utf8))
    }
    func thread(id: String, format: String) async throws -> GmailThread {
        let (labels, history): (Set<String>, Int) = try lock.withLock {
            if offline { throw Offline() }
            guard let labels = threads[id] else { throw GmailError.http(404, "not found") }
            return (labels, historyIds[id] ?? 1)
        }
        let labelList = labels.sorted().map { "\"\($0)\"" }.joined(separator: ",")
        let date = Int(Date().timeIntervalSince1970 * 1000)
        let json = #"""
        {"id":"\#(id)","historyId":"\#(history)","messages":[{"id":"m\#(id)","threadId":"\#(id)","labelIds":[\#(labelList)],
        "snippet":"Hello","internalDate":"\#(date)","payload":{"headers":[{"name":"Subject","value":"Graph \#(id)"},
        {"name":"From","value":"Someone <someone@example.com>"}]}}]}
        """#
        return try JSONDecoder().decode(GmailThread.self, from: Data(json.utf8))
    }
}

@MainActor
final class SyncStateGraphTests: XCTestCase {
    private let email = "graph@example.com"
    private let threadId = "g1"
    private var container: ModelContainer!
    private var model: AppModel!
    private var gmail: FakeGmailServer!
    /// Earlier edges' stores and models: a model's own tasks (the Inbox count check after a move) can outlive the
    /// edge, and the store has to outlive them, as it does in the app.
    private static var retired: [(ModelContainer, AppModel)] = []

    override func setUp() async throws {
        AppModel.undoWindow = .milliseconds(30)
        AppModel.triageUndoWindow = .milliseconds(30)
    }

    override func tearDown() async throws {
        model?.stopBackgroundWork()
        AppModel.undoWindow = .seconds(5)
        AppModel.triageUndoWindow = .seconds(8)
        if let container, let model { Self.retired.append((container, model)) }
        model = nil; container = nil; gmail = nil
    }

    // MARK: The graph

    /// Every state reachable from a new, unread Inbox conversation.
    static let reachable: [MailState] = {
        var seen: [MailState] = [MailState(place: .inbox, unread: true)]
        var queue = seen
        while !queue.isEmpty {
            let state = queue.removeFirst()
            for action in MailAction.allCases {
                if let next = action.apply(state), !seen.contains(next) { seen.append(next); queue.append(next) }
            }
        }
        return seen
    }()

    static var edges: [(MailState, MailAction, MailState)] {
        reachable.flatMap { state in MailAction.allCases.compactMap { action in action.apply(state).map { (state, action, $0) } } }
    }

    func testTheGraphReachesEveryPlace() {
        XCTAssertEqual(Set(Self.reachable.map(\.place)), Set(MailPlace.allCases))
        XCTAssertEqual(Self.reachable.count, 9, "read/unread in four places, and gone")
    }

    /// Every edge, online: the cache shows it at once, Gmail agrees once the undo window ends, a sync afterwards
    /// changes nothing, and the Inbox count always matches the list.
    func testEveryTransitionOnline() async throws {
        var failures: [String] = []
        for (from, action, to) in Self.edges {
            try fresh(at: from)
            await perform(action)
            let edge = "\(from) --\(action.rawValue)--> \(to)"
            // Deleting for good waits for Gmail (after a confirmation); everything else shows at once.
            if to.place != .gone, let problem = localProblem(expected: to) { failures.append("\(edge): right away, \(problem)") }
            await settle { self.gmailState == to && self.localState == to }
            if gmailState != to { failures.append("\(edge): Gmail shows \(describe(gmailLabels)), expected \(to)") }
            if let problem = localProblem(expected: to) { failures.append("\(edge): after Gmail, \(problem)") }
            await syncFromGmail()
            if let problem = localProblem(expected: to) { failures.append("\(edge): after a sync, \(problem)") }
            model.stopBackgroundWork()
        }
        XCTAssert(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    /// Every edge, offline: the change shows, Gmail refuses, and the conversation goes back where it was (in the
    /// cache, the counts and Gmail) with an error shown.
    func testEveryTransitionOfflineRollsBack() async throws {
        var failures: [String] = []
        for (from, action, to) in Self.edges {
            try fresh(at: from)
            gmail.offline = true
            await perform(action)
            let edge = "\(from) --\(action.rawValue)--> \(to) offline"
            await settle { self.localState == from && self.model.lastError != nil }
            if gmailState != from { failures.append("\(edge): Gmail changed to \(describe(gmailLabels))") }
            if let problem = localProblem(expected: from) { failures.append("\(edge): \(problem)") }
            if model.lastError == nil { failures.append("\(edge): no error was shown") }
            model.stopBackgroundWork()
        }
        XCTAssert(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    /// Every move inside its undo window: Undo puts it back and Gmail never hears of it.
    func testUndoInsideTheWindowNeverReachesGmail() async throws {
        AppModel.triageUndoWindow = .seconds(5)
        var failures: [String] = []
        for (from, action, to) in Self.edges where [.e, .delete, .spam].contains(action) && to.place != .gone {
            try fresh(at: from)
            await perform(action)
            model.undoTriage()
            let edge = "\(from) --\(action.rawValue)--> undo"
            if let problem = localProblem(expected: from) { failures.append("\(edge): \(problem)") }
            try? await Task.sleep(for: .milliseconds(50))
            if gmail.writeCount != 0 { failures.append("\(edge): Gmail was written to: \(gmail.writes)") }
            model.stopBackgroundWork()
        }
        XCTAssert(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    /// A sync that lands while a move waits out its undo window doesn't undo it on screen.
    func testSyncDuringTheUndoWindowKeepsTheMove() async throws {
        AppModel.triageUndoWindow = .seconds(5)
        var failures: [String] = []
        for (from, action, to) in Self.edges where [.e, .delete, .spam].contains(action) && to.place != .gone {
            try fresh(at: from)
            await perform(action)
            await model.refresh()
            if let problem = localProblem(expected: to) { failures.append("\(from) --\(action.rawValue)--> sync: \(problem)") }
            model.stopBackgroundWork()
        }
        XCTAssert(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    /// Every path of up to three actions from a new unread Inbox conversation, in one session (no reset between
    /// steps), with the same checks after each step.
    func testEveryPathOfThreeActions() async throws {
        var paths: [[MailAction]] = [[]]
        for _ in 0..<3 {
            paths = paths.flatMap { path -> [[MailAction]] in
                let state = path.reduce(MailState(place: .inbox, unread: true) as MailState?) { $0.flatMap($1.apply) }
                guard let state else { return [] }
                let next = MailAction.allCases.filter { $0.apply(state) != nil }
                return next.isEmpty ? [path] : next.map { path + [$0] }
            }
        }
        XCTAssertGreaterThan(paths.count, 30)
        var failures: [String] = []
        for path in paths {
            var expected = MailState(place: .inbox, unread: true)
            try fresh(at: expected)
            for (index, action) in path.enumerated() {
                guard let next = action.apply(expected) else { break }
                await perform(action)
                await settle { self.gmailState == next && self.localState == next }
                expected = next
                let steps = path.prefix(index + 1).map(\.rawValue).joined(separator: " → ")
                if gmailState != expected { failures.append("[\(steps)] Gmail shows \(describe(gmailLabels)), expected \(expected)") }
                if let problem = localProblem(expected: expected) { failures.append("[\(steps)] \(problem)") }
            }
            model.stopBackgroundWork()
        }
        XCTAssert(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    // MARK: Driving the app

    private func fresh(at state: MailState) throws {
        model?.stopBackgroundWork()
        if let container, let model { Self.retired.append((container, model)) }
        container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        context.insert(MailAccount(email: email))
        let thread = MailThread(accountEmail: email, threadId: threadId)
        thread.subject = "Graph"
        thread.lastDate = Date()
        thread.messageCount = 1
        thread.setLabels(state.labels.sorted())
        context.insert(thread)
        let inboxUnread = state.place == .inbox && state.unread ? 1 : 0
        context.insert(MailLabel(accountEmail: email, labelId: "INBOX", name: "Inbox", isSystem: true, unreadCount: inboxUnread))
        try context.save()

        gmail = FakeGmailServer()
        gmail.put(threadId, labels: state.labels)
        model = AppModel(container: container)
        let server = gmail!
        model.sync.makeSource = { _ in server }
        model.makeWriter = { _ in server }
        model.fullAccessCheck = { _ in true }
        // The history ids match, so a sync doesn't refetch until Gmail changes.
        thread.historyId = "2"
        try context.save()
    }

    private func perform(_ action: MailAction) async {
        let key = MailThread.key(email, threadId)
        switch action {
        case .markRead, .markUnread: model.toggleUnread(key)
        case .e: model.triage(.archive, key, next: nil)
        case .spam: model.triage(.spam, key, next: nil)
        case .delete:
            model.triage(.delete, key, next: nil)
            if model.deleteForeverRequest != nil { model.confirmDeleteForever() }
        }
        await Task.yield()
    }

    /// Waits (briefly) for a condition: the undo window and Gmail's reply happen on their own tasks.
    private func settle(_ done: () -> Bool) async {
        for _ in 0..<60 {
            if done() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func syncFromGmail() async {
        _ = try? await model.sync.syncThreads(for: email, labelId: "INBOX")
        _ = try? await model.sync.syncThreads(for: email, labelId: nil)
        // A sync only sees threads Gmail lists; one deleted for good never comes back.
    }

    // MARK: Reading state

    private var cached: MailThread? {
        let key = MailThread.key(email, threadId)
        return try? container.mainContext.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first
    }
    private var localLabels: Set<String>? { cached.map { Set($0.labelIds) } }
    private var gmailLabels: Set<String>? { gmail.labels(threadId) }
    private func state(_ labels: Set<String>?) -> MailState? {
        guard let place = MailPlace.of(labels) else { return nil }
        return MailState(place: place, unread: labels?.contains("UNREAD") ?? false)
    }
    private var localState: MailState? { state(localLabels) }
    private var gmailState: MailState? { state(gmailLabels) }
    private func describe(_ labels: Set<String>?) -> String { labels.map { "[\($0.sorted().joined(separator: ", "))]" } ?? "deleted" }

    /// What's wrong with the cache, if anything: the conversation's state, its unread flag, and the Inbox count.
    private func localProblem(expected: MailState) -> String? {
        let labels = localLabels
        guard let local = state(labels) else { return "the cache has it in two places: \(describe(labels))" }
        if local != expected { return "the cache shows \(local) \(describe(labels)), expected \(expected)" }
        if let thread = cached, thread.isUnread != expected.unread { return "isUnread is \(thread.isUnread)" }
        let key = MailLabel.key(email, "INBOX")
        let count = (try? container.mainContext.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == key })).first?.unreadCount) ?? -1
        let shown = expected.place == .inbox && expected.unread ? 1 : 0
        if count != shown { return "the Inbox count is \(count), but the list shows \(shown) unread" }
        return nil
    }
}
