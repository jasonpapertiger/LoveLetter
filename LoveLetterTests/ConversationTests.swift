import SwiftData
import SwiftUI
import XCTest
@testable import LoveLetter

final class ConversationLayoutTests: XCTestCase {
    private let ids = (0..<12).map { "m\($0)" }

    func testDefaultsOpenNewestAndUnread() {
        let messages = ids.enumerated().map { (id: $0.element, isUnread: $0.offset == 5) }
        XCTAssertEqual(ConversationLayout.defaultExpanded(messages), ["m11", "m5"])
        XCTAssertEqual(ConversationLayout.defaultExpanded([]), [])
        XCTAssertEqual(ConversationLayout.defaultExpanded([("only", false)]), ["only"])
    }

    func testLongRunsFoldTheMiddle() {
        // m0...m4 closed (5 > 4: fold), m5 open, m6...m10 closed (5: fold), m11 open.
        let items = ConversationLayout.items(ids: ids, expanded: ["m5", "m11"], revealedGroups: [])
        XCTAssertEqual(items, [
            .collapsed(0), .earlier(id: "m1", indices: [1, 2]), .collapsed(3), .collapsed(4),
            .expanded(5),
            .collapsed(6), .earlier(id: "m7", indices: [7, 8]), .collapsed(9), .collapsed(10),
            .expanded(11),
        ])
        XCTAssertEqual(ConversationLayout.focusable(items), [0, 3, 4, 5, 6, 9, 10, 11])
    }

    func testShortRunsStayAsLines() {
        let items = ConversationLayout.items(ids: Array(ids.prefix(5)), expanded: ["m4"], revealedGroups: [])
        XCTAssertEqual(items, [.collapsed(0), .collapsed(1), .collapsed(2), .collapsed(3), .expanded(4)])
    }

    func testRevealedGroupsUnfold() {
        let items = ConversationLayout.items(ids: ids, expanded: ["m11"], revealedGroups: ["m1"])
        XCTAssertEqual(items.count, 12)
        XCTAssertFalse(items.contains { if case .earlier = $0 { return true }; return false })
    }

    func testEverythingOpen() {
        let items = ConversationLayout.items(ids: ids, expanded: Set(ids), revealedGroups: [])
        XCTAssertEqual(items, (0..<12).map { .expanded($0) })
    }
}

@MainActor
final class ConversationStateTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!

    override func setUp() async throws {
        container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        model = AppModel(container: container)
    }

    func testLongDemoThreadOpensWithNewestAndUnread() {
        model.showThread(MailThread.key(DemoData.personal, "demo-15"))
        let messages = model.openThread?.messages ?? []
        XCTAssertEqual(messages.count, 12)
        XCTAssertTrue(model.isExpanded(messages[11].id))
        XCTAssertTrue(model.isExpanded(messages[5].id), "the unread one opens")
        XCTAssertFalse(model.isExpanded(messages[0].id))
        XCTAssertFalse(model.isMaterialized(messages[0].id), "closed messages aren't built until opened")
        XCTAssertTrue(model.conversationItems.contains { if case .earlier = $0 { return true }; return false })
        XCTAssertEqual(model.focusedMessageId, messages[11].id)
    }

    func testTogglesFocusAndReset() {
        let key = MailThread.key(DemoData.personal, "demo-15")
        model.showThread(key)
        let messages = model.openThread!.messages
        model.setExpanded(messages[0].id, true)
        XCTAssertTrue(model.isExpanded(messages[0].id)); XCTAssertTrue(model.isMaterialized(messages[0].id))
        model.setExpanded(messages[0].id, false)
        XCTAssertFalse(model.isExpanded(messages[0].id)); XCTAssertTrue(model.isMaterialized(messages[0].id), "kept for reuse")

        model.moveConversationFocus(by: -1)
        XCTAssertNotEqual(model.focusedMessageId, messages[11].id)
        for _ in 0..<30 { model.moveConversationFocus(by: -1) }
        XCTAssertEqual(model.focusedMessageId, messages[0].id, "focus stops at the first message")

        model.toggleExpandAll()
        XCTAssertTrue(messages.allSatisfy { model.isExpanded($0.id) })
        model.toggleExpandAll()
        XCTAssertFalse(model.isExpanded(messages[0].id))
        XCTAssertTrue(model.isExpanded(messages[11].id))

        // Reopening keeps what you opened.
        model.setExpanded(messages[2].id, true)
        model.showThread(MailThread.key(DemoData.personal, "demo-1"))
        model.showThread(key)
        XCTAssertTrue(model.isExpanded(messages[2].id))
    }

    func testSentReplyOpensOnArrival() {
        AppModel.undoWindow = .seconds(5)
        model.showThread(MailThread.key(DemoData.personal, "demo-15"))
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "Pencils ready.")]))
        model.sendComposer()
        let sent = model.openThread!.messages.last!
        XCTAssertTrue(model.isExpanded(sent.id))
        model.undoSend()
        model.discardComposer()
    }

    func testRepliedMarker() throws {
        let replied = try container.mainContext.fetch(FetchDescriptor<MailThread>()).filter(\.lastFromMe).map(\.threadId).sorted()
        XCTAssertEqual(replied, ["demo-10", "demo-11", "demo-18"])
    }
}

@MainActor
final class ConversationSwitchTests: XCTestCase {
    /// While one thread crossfades out and another opens, the old view lays out its own messages.
    func testItemsForAThreadOnItsWayOut() throws {
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        model.showThread(MailThread.key(DemoData.personal, "demo-1"))
        let leaving = try XCTUnwrap(model.openThread)
        model.showThread(MailThread.key(DemoData.personal, "demo-15"))
        let items = model.conversationItems(for: leaving)
        let indices = items.flatMap { item -> [Int] in
            switch item {
            case .expanded(let i), .collapsed(let i): [i]
            case .earlier(_, let list): list
            }
        }
        XCTAssertTrue(indices.allSatisfy { leaving.messages.indices.contains($0) })
        XCTAssertEqual(indices.count, leaving.messages.count)
    }
}

/// Swipes need real intent: a light swipe springs back; past 45% (or a deliberate flick) it commits.
@MainActor
final class SwipeTests: XCTestCase {
    func testLightSwipesDontCommit() {
        let swipe = SwipeController()
        swipe.width = 330
        var commits: [(String, HorizontalEdge)] = []
        swipe.onCommit = { commits.append(($0, $1)) }

        swipe.move("a", by: 60); swipe.end("a", flick: 10)
        XCTAssertTrue(commits.isEmpty, "a short, slow swipe springs back")

        swipe.move("b", by: 60); swipe.end("b", flick: 60)
        XCTAssertTrue(commits.isEmpty, "a fast flick that barely moved doesn't count")

        swipe.move("c", by: 100); swipe.end("c", flick: 60)
        XCTAssertEqual(commits.map(\.0), ["c"], "a deliberate flick a quarter across counts")

        swipe.move("d", by: -260); swipe.end("d", flick: -5)
        XCTAssertEqual(commits.last?.0, "d")
        XCTAssertEqual(commits.last?.1, .leading, "left is delete")
    }
}

/// E / # / S / U: the hovered card wins, then the selection; keys outside the list don't count.
/// A message you closed stays closed when you come back, after a refresh, and an unread one opens only once.
@MainActor
final class ConversationMemoryTests: XCTestCase {
    func testClosedStaysClosedAndReadDoesNotReopen() async throws {
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        let book = MailThread.key(DemoData.personal, "demo-15")
        model.showThread(book)
        guard let messages = model.openThread?.messages,
              let unread = messages.first(where: \.isUnread) else { return XCTFail("an unread message in the book club") }
        XCTAssertTrue(model.isExpanded(unread.id), "unread opens on the first visit")

        // Come back: it's been read, so it no longer opens by itself.
        model.showThread(MailThread.key(DemoData.personal, "demo-1"))
        model.showThread(book)
        XCTAssertFalse(model.isExpanded(unread.id), "read now, so closed by default")
        XCTAssertEqual(model.openThread?.messages.first { $0.id == unread.id }?.isUnread, false)

        // Open the oldest, leave, come back: still open. Close it, come back: still closed.
        let oldest = messages[0].id
        model.setExpanded(oldest, true)
        model.showThread(MailThread.key(DemoData.personal, "demo-1"))
        model.showThread(book)
        XCTAssertTrue(model.isExpanded(oldest))
        model.setExpanded(oldest, false)
        model.showThread(MailThread.key(DemoData.personal, "demo-1"))
        model.showThread(book)
        XCTAssertFalse(model.isExpanded(oldest))

        // A refresh doesn't reset it.
        await model.refresh()
        model.syncConversation()
        XCTAssertFalse(model.isExpanded(oldest))
        XCTAssertTrue(model.isExpanded(messages.last!.id), "the newest stays open")
    }
}

final class TriageTargetTests: XCTestCase {
    func testResolve() {
        let keys = ["a", "b", "c"]
        XCTAssertEqual(TriageTarget.resolve(hovered: "c", selected: "a", in: keys), "c")
        XCTAssertEqual(TriageTarget.resolve(hovered: nil, selected: "a", in: keys), "a")
        XCTAssertEqual(TriageTarget.resolve(hovered: "gone", selected: "b", in: keys), "b")
        XCTAssertNil(TriageTarget.resolve(hovered: nil, selected: "zzz", in: keys))
        XCTAssertNil(TriageTarget.resolve(hovered: nil, selected: nil, in: keys))
    }

    @MainActor
    func testSuspendedHoverFallsBackUntilThePointerMoves() {
        let swipe = SwipeController()
        swipe.hover("b", true)
        XCTAssertEqual(swipe.effectiveHoveredKey, "b")
        swipe.suspendHover()   // j/k or a scroll: the pointer hasn't moved
        XCTAssertNil(swipe.effectiveHoveredKey)
        swipe.hover("c", true) // the pointer moved onto another card
        XCTAssertEqual(swipe.effectiveHoveredKey, "c")
    }
}
