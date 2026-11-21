import SwiftData
import XCTest
@testable import LoveLetter

// The app's screen graph: what's on screen (a mailbox list, an open email, a reply, a new message, settings,
// search) and the actions that move between them. A walk tries every path of up to three actions from a fresh
// launch, on the demo mailboxes, and checks the same rules after every step. Odd orders (archive while replying,
// switch mailbox mid-search, undo after closing) are where sequence bugs hide.

@MainActor
final class AppStateGraphTests: XCTestCase {
    enum Step: String, CaseIterable {
        case inbox, starred, archiveBox, openFirst, openSecond, close, reply, discard, newMessage
        case settings, closePanel, search, closeSearch, archiveOpen, deleteOpen, undo, sidebar, listLayout
    }

    private var container: ModelContainer!
    private var model: AppModel!
    /// Stores and models from earlier paths (their own tasks may still be running; the store must outlive them).
    private static var retired: [(ModelContainer, AppModel)] = []

    override func setUp() async throws {
        AppModel.undoWindow = .milliseconds(30)
        AppModel.triageUndoWindow = .seconds(5)
    }

    override func tearDown() async throws {
        if let container, let model { model.stopBackgroundWork(); Self.retired.append((container, model)) }
        AppModel.undoWindow = .seconds(5)
        AppModel.triageUndoWindow = .seconds(8)
        model = nil; container = nil
    }

    /// Which steps make sense now (a person can't press Undo with nothing to undo, or Reply with nothing open).
    private func available() -> [Step] {
        Step.allCases.filter { step in
            switch step {
            case .reply, .archiveOpen, .deleteOpen: model.openThread?.isLoading == false && !(model.openThread?.messages.isEmpty ?? true)
            case .close: model.openThread != nil
            case .discard: model.composer != nil
            case .closePanel: model.openPanel != nil
            case .closeSearch: model.searchQuery != nil
            case .undo: model.pendingTriage != nil
            case .openFirst: !threads().isEmpty
            case .openSecond: threads().count > 1
            default: true
            }
        }
    }

    private func perform(_ step: Step) {
        switch step {
        case .inbox: model.select(.unifiedInbox)
        case .starred: model.select(.unified(labelId: "STARRED"))
        case .archiveBox: model.select(.unified(labelId: LabelCatalog.archive))
        case .openFirst: if let key = threads().first?.key { model.showThread(key) }
        case .openSecond: if let key = threads().dropFirst().first?.key { model.showThread(key) }
        case .close: model.closeThread()
        case .reply: model.startComposer(.reply)
        case .discard: model.discardComposer()
        case .newMessage: model.startNewMessage()
        case .settings: model.openSettings()
        case .closePanel: model.closePanel()
        case .search: model.openSearch()
        case .closeSearch: model.closeSearch()
        case .archiveOpen: if let key = model.openThread?.key { model.triage(.archive, key, next: nil) }
        case .deleteOpen: if let key = model.openThread?.key { model.triage(.delete, key, next: nil) }
        case .undo: model.undoTriage()
        case .sidebar: model.toggleSidebar()
        case .listLayout: model.layout = model.layout == .list ? .sideBySide : .list
        }
    }

    /// The rules that hold on every screen. Returns what's broken.
    private func problems(countsMatchedAtStart: Bool) -> [String] {
        var found: [String] = []
        if let open = model.openThread {
            if model.selectedThreadKey != open.key { found.append("open email \(open.key) isn't the selected one (\(model.selectedThreadKey ?? "none"))") }
            if cached(open.key) == nil { found.append("open email \(open.key) isn't in the store") }
            if !open.isLoading && open.messages.isEmpty { found.append("open email has no messages") }
        }
        if let composer = model.composer, !composer.isNewMessage {
            if composer.threadKey != model.openThread?.key { found.append("a reply to \(composer.threadKey) is open on \(model.openThread?.key ?? "no email")") }
        }
        if let pending = model.pendingTriage, cached(pending.threadKey) == nil {
            found.append("the undoable move points at a conversation that's gone")
        }
        if let key = model.openThread?.key, let thread = cached(key), model.pendingTriage?.threadKey == key,
           model.pendingTriage?.wasOpen == true, thread.labelIds == model.pendingTriage?.previousLabels {
            found.append("the email that was just moved is still open where it was")
        }
        if countsMatchedAtStart {
            for email in DemoData.accountEmails {
                let shown = inboxUnreadInList(email), count = inboxCount(email)
                if shown != count { found.append("\(email) Inbox count is \(count), the list has \(shown) unread") }
            }
        }
        return found
    }

    func testEveryPathOfThreeSteps() throws {
        // The paths, built by actually walking (what's available depends on where you are).
        var failures: [String] = []
        var walked = 0
        func walk(_ path: [Step]) throws {
            guard path.count < 3 else { return }
            try fresh()
            for step in path { perform(step); drain() }
            for step in available() {
                try fresh()
                let matched = DemoData.accountEmails.allSatisfy { inboxUnreadInList($0) == inboxCount($0) }
                var done: [Step] = []
                for previous in path + [step] {
                    perform(previous); drain(); done.append(previous)
                    let found = problems(countsMatchedAtStart: matched)
                    if !found.isEmpty {
                        failures.append("[\(done.map(\.rawValue).joined(separator: " → "))] " + found.joined(separator: "; "))
                        break
                    }
                }
                walked += 1
                try walk(path + [step])
            }
        }
        try walk([])
        XCTAssertGreaterThan(walked, 500, "the walk covered \(walked) paths")
        // One line per distinct problem (the same bug reached by many paths shows once, with its shortest path).
        var seen: Set<String> = [], unique: [String] = []
        for failure in failures.sorted(by: { $0.count < $1.count }) {
            let problem = failure.split(separator: "]", maxSplits: 1).last.map(String.init) ?? failure
            if seen.insert(problem.replacingOccurrences(of: #"demo-\d+"#, with: "…", options: .regularExpression)).inserted { unique.append(failure) }
        }
        XCTAssert(unique.isEmpty, "\(failures.count) failing paths of \(walked):\n" + unique.prefix(20).joined(separator: "\n"))
    }

    // MARK: Helpers

    private func fresh() throws {
        if let container, let model { model.stopBackgroundWork(); Self.retired.append((container, model)) }
        container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        model = AppModel(container: container)
        model.layout = .sideBySide
        drain()
    }

    /// Lets queued main-thread work run (triage requests and selection changes hop through the main queue).
    private func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }

    /// The current list's conversations, newest first (what openFirst / openSecond click).
    private func threads() -> [MailThread] {
        let label = model.selection?.labelId ?? "INBOX"
        let all = (try? container.mainContext.fetch(FetchDescriptor<MailThread>(sortBy: [SortDescriptor(\.lastDate, order: .reverse)]))) ?? []
        return all.filter { thread in
            let labels = thread.labelIds
            if label == LabelCatalog.archive { return !labels.contains("INBOX") && !labels.contains("TRASH") && !labels.contains("SPAM") }
            return labels.contains(label)
        }
    }

    private func cached(_ key: String) -> MailThread? {
        try? container.mainContext.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first
    }

    private func inboxUnreadInList(_ email: String) -> Int {
        let inbox = MailThread.token("INBOX"), unread = MailThread.token("UNREAD")
        return (try? container.mainContext.fetchCount(FetchDescriptor<MailThread>(predicate: #Predicate {
            $0.accountEmail == email && $0.labelTokens.contains(inbox) && $0.labelTokens.contains(unread)
        }))) ?? -1
    }

    private func inboxCount(_ email: String) -> Int {
        let key = MailLabel.key(email, "INBOX")
        return (try? container.mainContext.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == key })).first?.unreadCount) ?? -1
    }
}
