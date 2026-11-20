import AppKit
import SwiftData
import SwiftUI
import XCTest
@testable import LoveLetter

/// AppModel on an in-memory demo store: triage and send undo windows, drafts, recipients.
@MainActor
final class ModelFlowTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!

    override func setUp() async throws {
        AppModel.undoWindow = .milliseconds(250)
        AppModel.triageUndoWindow = .milliseconds(250)
        container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        model = AppModel(container: container)
    }

    override func tearDown() async throws {
        model?.stopBackgroundWork()
        AppModel.undoWindow = .seconds(5)
        AppModel.triageUndoWindow = .seconds(8)
        model = nil
        container = nil
    }

    /// Clicking the mailbox that's already open (in the sidebar) closes the open email: back to its list.
    func testClickingTheOpenMailboxReturnsToItsList() {
        model.select(.unifiedInbox)
        model.showThread(key("demo-25"))
        XCTAssertNotNil(model.openThread)
        model.select(.unifiedInbox)
        XCTAssertNil(model.openThread)
        XCTAssertNil(model.selectedThreadKey)
        XCTAssertEqual(model.selection, .unifiedInbox)
    }

    /// One account at a time: the picker shows the first account to start; its numbers are the Inbox's new mail,
    /// or (a setting) every conversation in its Inbox, pitches aside either way.
    func testAccountCounts() throws {
        let account = try XCTUnwrap(model.sidebarScope)
        XCTAssertEqual(account, model.visibleAccountEmails.first)
        let labels = try container.mainContext.fetch(FetchDescriptor<MailLabel>())
        let unread = model.accountCount(labels, account: account)
        XCTAssertEqual(unread, model.inboxUnreadShown(labels, account: account))
        model.setAccountCountStyle(.total)
        let total = model.accountCount(labels, account: account)
        XCTAssertGreaterThanOrEqual(total, unread)
        XCTAssertGreaterThan(total, 0)
        model.setAccountCountStyle(.unread)
    }

    /// An expired sign-in is quiet: no alert, the account is marked "Signed out" (and isn't synced again), and its
    /// other state stays. Another account isn't touched.
    func testExpiredSignInMarksAccountQuietly() throws {
        let context = container.mainContext
        let work = MailAccount(email: "work@example.com")
        work.nickname = "Work"
        context.insert(work)
        context.insert(MailAccount(email: "home@example.com"))
        try context.save()

        model.report("Couldn\u{2019}t refresh your mail", AuthError.signedOut("work@example.com"), retry: true)

        XCTAssertNil(model.lastError, "no alert for an expired sign-in")
        let accounts = try context.fetch(FetchDescriptor<MailAccount>())
        XCTAssertEqual(accounts.first { $0.email == "work@example.com" }?.needsReauth, true)
        XCTAssertEqual(accounts.first { $0.email == "work@example.com" }?.nickname, "Work", "settings are kept")
        XCTAssertEqual(accounts.first { $0.email == "home@example.com" }?.needsReauth, false)
    }

    private func key(_ id: String, _ account: String = DemoData.personal) -> String { MailThread.key(account, id) }
    private func thread(_ key: String) -> MailThread? {
        try? container.mainContext.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first
    }
    private func inboxUnread(_ account: String = DemoData.personal) -> Int {
        let labelKey = MailLabel.key(account, "INBOX")
        return (try? container.mainContext.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == labelKey })).first?.unreadCount) ?? -1
    }
    private func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    // MARK: Triage

    func testArchiveUndoRestoresLabelsAndUnread() {
        let lisbon = key("demo-5")
        let before = inboxUnread()
        XCTAssertTrue(thread(lisbon)!.isUnread)
        model.triage(.archive, lisbon, next: nil)
        XCTAssertFalse(thread(lisbon)!.labelIds.contains("INBOX"))
        XCTAssertEqual(inboxUnread(), before - 1)
        model.undoTriage()
        XCTAssertTrue(thread(lisbon)!.labelIds.contains("INBOX"))
        XCTAssertEqual(inboxUnread(), before)
        XCTAssertNil(model.pendingTriage)
    }

    func testRepeatedTriageOnSameThreadIsIgnored() {
        let lisbon = key("demo-5")
        model.triage(.delete, lisbon, next: nil)
        let labels = thread(lisbon)!.labelIds
        model.triage(.delete, lisbon, next: nil)
        XCTAssertEqual(thread(lisbon)!.labelIds, labels, "no double TRASH, no state change")
        XCTAssertEqual(labels.filter { $0 == "TRASH" }.count, 1)
        model.undoTriage()
        XCTAssertTrue(thread(lisbon)!.labelIds.contains("INBOX"))
        XCTAssertFalse(thread(lisbon)!.labelIds.contains("TRASH"))
    }

    func testSecondTriageCommitsTheFirst() {
        model.triage(.archive, key("demo-1"), next: nil)
        model.triage(.archive, key("demo-3"), next: nil)
        XCTAssertEqual(model.pendingTriage?.threadKey, key("demo-3"))
        model.undoTriage()
        XCTAssertFalse(thread(key("demo-1"))!.labelIds.contains("INBOX"), "the first archive stays done")
        XCTAssertTrue(thread(key("demo-3"))!.labelIds.contains("INBOX"))
    }

    func testTriageOfOpenThreadMovesOnAndUndoReturns() {
        model.showThread(key("demo-1"))
        model.triage(.archive, key("demo-1"), next: key("demo-3"))
        XCTAssertEqual(model.selectedThreadKey, key("demo-3"))
        model.showThread(key("demo-7"))
        model.undoTriage()
        XCTAssertEqual(model.selectedThreadKey, key("demo-1"))
    }

    func testUndoWindowExpires() async {
        model.triage(.archive, key("demo-1"), next: nil)
        await wait(450)
        XCTAssertNil(model.pendingTriage)
        model.undoTriage()
        XCTAssertFalse(thread(key("demo-1"))!.labelIds.contains("INBOX"), "undo after the window does nothing")
    }

    func testArchiveFromReadingPaneWithoutAListStillArchives() async {
        let k = key("demo-1")
        model.showThread(k)
        model.requestTriageOfOpenThread(.archive)
        await wait(50)
        XCTAssertFalse(thread(k)?.labelIds.contains("INBOX") ?? true)
        XCTAssertEqual(model.pendingTriage?.action, .archive)
        model.undoTriage()
        XCTAssertTrue(thread(k)?.labelIds.contains("INBOX") ?? false)
    }

    func testArchiveMovesBackAndTrashRestoresOrDeletesForever() async {
        let k = key("demo-1")
        model.triage(.archive, k, next: nil)
        XCTAssertFalse(thread(k)?.labelIds.contains("INBOX") ?? true, "archived: in Archive now")
        XCTAssertEqual(model.triageAction(.archive, for: k), .moveToInbox)
        model.triage(.archive, k, next: nil)            // E again at once: ignored (double press)
        XCTAssertFalse(thread(k)?.labelIds.contains("INBOX") ?? true)
        await wait(300)                                 // the undo window passes
        model.triage(.archive, k, next: nil)            // E in Archive
        XCTAssertTrue(thread(k)?.labelIds.contains("INBOX") ?? false, "back in the Inbox")
        model.undoTriage()
        XCTAssertFalse(thread(k)?.labelIds.contains("INBOX") ?? true, "undo puts it back in Archive")

        let trashed = key("demo-20")
        XCTAssertEqual(model.triageAction(.archive, for: trashed), .restore)
        XCTAssertEqual(model.triageAction(.delete, for: trashed), .deleteForever)
        model.triage(.delete, trashed, next: nil)       // # in Trash asks first
        XCTAssertEqual(model.deleteForeverRequest, trashed)
        XCTAssertNotNil(thread(trashed))
        model.cancelDeleteForever()
        model.triage(.archive, trashed, next: nil)      // E in Trash restores to the Inbox
        XCTAssertEqual(thread(trashed)?.labelIds.contains("TRASH"), false)
        XCTAssertEqual(thread(trashed)?.labelIds.contains("INBOX"), true)
        model.undoTriage()
        model.triage(.delete, trashed, next: nil)
        model.confirmDeleteForever()
        XCTAssertNil(thread(trashed), "gone for good (demo)")
    }

    func testArchiveMailboxesExistForEachAccount() {
        for account in [DemoData.personal, DemoData.work] {
            let labelKey = MailLabel.key(account, "ARCHIVE")
            XCTAssertEqual((try? container.mainContext.fetchCount(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == labelKey }))) ?? 0, 1)
        }
        XCTAssertTrue(thread(key("demo-18")).map { !$0.labelIds.contains("INBOX") } ?? false, "a seeded archived thread")
    }

    func testEscapeOrder() {
        let saved = model.layout
        defer { model.layout = saved }
        model.layout = .sideBySide
        XCTAssertEqual(model.escapeAction, .none)
        model.showThread(key("demo-20"))                // in Trash
        model.toggleDetails(model.openThread!.messages[0].id)
        model.triage(.delete, key("demo-20"), next: nil) // "Delete forever?"
        model.openSettings()
        XCTAssertEqual(model.escapeAction, .closePanel)
        model.handleEscape()
        XCTAssertEqual(model.escapeAction, .cancelDeleteForever)
        model.handleEscape()
        XCTAssertEqual(model.escapeAction, .closeDetails)
        model.handleEscape()
        XCTAssertEqual(model.escapeAction, .closeThread)
        model.handleEscape()
        XCTAssertNil(model.openThread, "closed, just the list")
        XCTAssertEqual(model.lastClosedKey, key("demo-20"))
        XCTAssertEqual(model.escapeAction, .none)
        // List layout: back to the list instead.
        model.layout = .list
        model.openFromList(key("demo-1"))
        XCTAssertEqual(model.escapeAction, .backToList)
        model.handleEscape()
        XCTAssertFalse(model.showsListReader)
    }

    func testRemoteImagePolicyAndAlwaysSenders() {
        XCTAssertEqual(model.imagePolicy, .ask)
        XCTAssertFalse(model.loadsImages(from: "example.com"))
        model.alwaysLoadImages(from: "Example.com")
        XCTAssertTrue(model.loadsImages(from: "example.com"), "listed senders load (case-insensitive)")
        model.setImagePolicy(.never)
        XCTAssertFalse(model.loadsImages(from: "example.com"), "never wins")
        model.setImagePolicy(.always)
        XCTAssertTrue(model.loadsImages(from: "other.example"))
        model.setImagePolicy(.ask)
        model.stopAlwaysLoadingImages(from: "example.com")
        XCTAssertFalse(model.loadsImages(from: "example.com"))
    }

    func testImageOnlyMarketingIsDesigned() {
        let html = DemoData.messages(threadId: "demo-22", lastDate: Date()).first?.bodyHTML ?? ""
        let prepared = HTMLSanitizer.prepared(html)
        XCTAssertTrue(prepared.isDesigned(bulk: true))
        XCTAssertTrue(prepared.hasRemoteImages)
        XCTAssertTrue(prepared.html.contains("height:100%") || prepared.html.contains("height=\"100%\""),
                      "the fixture keeps the height:100% that used to collapse the sheet")
    }

    func testGrayBackdropReceiptIsDesigned() {
        let html = DemoData.messages(threadId: "demo-23", lastDate: Date()).first?.bodyHTML ?? ""
        let prepared = HTMLSanitizer.prepared(html)
        XCTAssertTrue(prepared.isDesigned(bulk: false), "a card on a backdrop gets the sheet, not the reader")
        XCTAssertTrue(HTMLWebView.dropBackdropScript.contains("backdropOf"), "the backdrop is found from the card outwards")
    }

    func testMarkSpamMenuOffersSenderAndDomain() async {
        let k = key("demo-14")
        model.showThread(k)
        model.openSpamMenu()
        await wait(100)
        guard let menu = model.spamMenu else { return XCTFail("the menu opens") }
        XCTAssertEqual(menu.threadKey, k)
        XCTAssertEqual(menu.choices.count, 3, "spam, block the sender, block their domain")
        XCTAssertEqual(model.escapeAction, .closeSpamMenu)
        model.moveSpamHighlight(by: 5)
        XCTAssertEqual(model.spamMenu?.highlighted, 2, "stops at the last row")
        model.handleEscape()
        XCTAssertNil(model.spamMenu, "Esc closes it")
        XCTAssertTrue(thread(k)?.labelIds.contains("INBOX") ?? false, "nothing changed")
    }

    func testFreeMailDomainsAreNeverOffered() {
        XCTAssertNil(AppModel.blockableDomain(of: "ann@gmail.com"))
        XCTAssertNil(AppModel.blockableDomain(of: "bo@Outlook.com"))
        XCTAssertNil(AppModel.blockableDomain(of: "no-address"))
        XCTAssertEqual(AppModel.blockableDomain(of: "news@Fernwood.example"), "fernwood.example")
    }

    func testMarkSpamMovesToSpamUndoAndNotSpam() async {
        let k = key("demo-14")
        model.triage(.spam, k, next: nil)
        XCTAssertEqual(model.pendingTriage?.action, .spam)
        XCTAssertTrue(thread(k)?.labelIds.contains("SPAM") ?? false)
        XCTAssertFalse(thread(k)?.labelIds.contains("INBOX") ?? true)
        model.undoTriage()
        XCTAssertTrue(thread(k)?.labelIds.contains("INBOX") ?? false, "undo puts it back")
        XCTAssertFalse(thread(k)?.labelIds.contains("SPAM") ?? true)
        model.triage(.spam, k, next: nil)
        await wait(300)                                   // the undo window passes
        XCTAssertEqual(AppModel.TriageAction.resolve(.archive, labels: thread(k)?.labelIds ?? []), .notSpam,
                       "in Spam, E is Not Spam")
        model.triage(.archive, k, next: nil)
        XCTAssertTrue(thread(k)?.labelIds.contains("INBOX") ?? false)
        XCTAssertFalse(thread(k)?.labelIds.contains("SPAM") ?? true)
        await wait(300)                                   // let its undo window close inside this test
    }

    func testSpamShortcutMatchesCommandBang() {
        func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                             context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false,
                             keyCode: code)!
        }
        XCTAssertTrue(SpamShortcut.matches(key("!", 18, [.command, .shift])), "⌘⇧1 on a US keyboard arrives as \"!\"")
        XCTAssertTrue(SpamShortcut.matches(key("1", 18, [.command, .shift])), "or as 1 with ⇧ elsewhere")
        XCTAssertFalse(SpamShortcut.matches(key("1", 18, [.command])), "⌘1 alone isn't it")
        XCTAssertTrue(SpamShortcut.matches(key("!", 18, [.shift])), "Gmail's ! on its own")
        XCTAssertFalse(SpamShortcut.matches(key("!", 18, [.control, .shift])), "not with ⌃")
    }

    func testSpamMenuUsesTheHoveredEmailNotTheOpenOne() async {
        model.showThread(key("demo-1"))                  // open
        model.openSpamMenu(for: key("demo-14"))          // hovered
        await wait(100)
        XCTAssertEqual(model.spamMenu?.threadKey, key("demo-14"))
        XCTAssertEqual(model.spamMenu?.address, "juniper@example.com", "names the hovered email's sender")
        model.chooseSpam(.spam)
        await wait(300)
        XCTAssertTrue(thread(key("demo-14"))?.labelIds.contains("SPAM") ?? false)
        XCTAssertFalse(thread(key("demo-1"))?.labelIds.contains("SPAM") ?? true, "the open one is untouched")
    }

    func testTriageInItsUndoWindowAtQuitIsSentNextLaunch() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LoveLetterTests.quit"))
        defaults.removePersistentDomain(forName: "LoveLetterTests.quit")
        model.triage(.spam, key("demo-14"), next: nil, block: "@example.com")
        model.saveTriageForQuit(defaults)
        let saved = try XCTUnwrap(defaults.data(forKey: AppModel.savedTriageKey))
        let pending = try JSONDecoder().decode(AppModel.PendingTriage.self, from: saved)
        XCTAssertEqual(pending.action, .spam)
        XCTAssertEqual(pending.block, "@example.com")
        model.commitTriageSavedAtQuit(defaults)
        XCTAssertNil(model.pendingTriage, "sent, not waiting again")
        XCTAssertNil(defaults.data(forKey: AppModel.savedTriageKey), "sent once")
        defaults.removePersistentDomain(forName: "LoveLetterTests.quit")
    }

    /// The real window and a real key press: hover a row (nothing open, nothing selected), press ⌘!, the menu opens
    /// for that row. Then the same with Gmail's "!".
    func testCommandBangOnAHoveredRowOpensTheMenuInTheWindow() async throws {
        let host = NSHostingView(rootView: MailView().environment(model).modelContainer(container))
        host.frame = NSRect(x: 0, y: 0, width: 1100, height: 700)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        for _ in 0..<5 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertNil(model.openThread)
        XCTAssertNil(model.selectedThreadKey)

        func press(_ chars: String, _ flags: NSEvent.ModifierFlags) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: chars,
                                         charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 18)!
            NSApp.postEvent(event, atStart: false)
            // Drain until our key has gone through (other window events may be queued ahead of it).
            while let next = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.2), inMode: .default, dequeue: true) {
                NSApp.sendEvent(next)
                if next.type == .keyDown, next.timestamp == event.timestamp { break }
            }
        }

        model.reportListHover(key("demo-14"), true)
        press("!", [.command, .shift])
        await wait(100)
        XCTAssertEqual(model.spamMenu?.threadKey, key("demo-14"), "⌘! opens the menu for the hovered row")
        model.closeSpamMenu()

        model.reportListHover(key("demo-14"), false)
        model.reportListHover(key("demo-13"), true)
        XCTAssertEqual(model.spamTarget, key("demo-13"))
        press("!", [.shift])
        await wait(100)
        XCTAssertEqual(model.spamMenu?.threadKey, key("demo-13"), "Gmail's ! works too")
        model.closeSpamMenu()
    }

    func testGmailDraftLabelMarksADraft() throws {
        let json = """
        {"id":"m1","threadId":"t1","labelIds":["DRAFT"],"snippet":"Friday works","internalDate":"1700000000000",
         "payload":{"mimeType":"text/plain","headers":[{"name":"From","value":"Me <me@example.com>"},
                                                       {"name":"To","value":"Theo <theo@example.com>"}],
                    "body":{"data":"RnJpZGF5IHdvcmtzLg"}}}
        """
        let message = try JSONDecoder().decode(GmailMessage.self, from: Data(json.utf8))
        XCTAssertTrue(ThreadMessage(gmail: message, me: "me@example.com").isDraft)
    }

    func testDraftFromAnotherAppShowsAsDraftNotReply() {
        let k = key("demo-24")
        model.showThread(k)
        XCTAssertEqual(model.openThread?.messages.last?.isDraft, true)
        XCTAssertEqual(model.openThread?.messages.first?.isDraft, false)
        XCTAssertFalse(thread(k)?.lastFromMe ?? true, "a draft isn't 'you replied'")
        XCTAssertTrue(thread(k)?.labelIds.contains("DRAFT") ?? false, "the list shows Draft")
    }

    func testEditDraftOpensItAndSavesBackToTheSameDraft() throws {
        let k = key("demo-24")
        model.showThread(k)
        let draft = try XCTUnwrap(model.openThread?.messages.last)
        model.editDraft(draft.id)
        let composer = try XCTUnwrap(model.composer)
        XCTAssertEqual(composer.gmailDraftMessageId, draft.id)
        XCTAssertTrue(composer.toText.contains("Theo"), "its recipients")
        XCTAssertTrue(composer.body.plainText.hasPrefix("Friday works"), "its words")
        model.setComposerBody(RichText(runs: [.init(text: "Friday at two, at the shop.")]))
        model.collapseComposer()
        XCTAssertNil(model.composer)
        XCTAssertEqual(model.openThread?.messages.last?.bodyText, "Friday at two, at the shop.", "the same draft, updated")
        XCTAssertEqual(model.openThread?.messages.last?.isDraft, true)
        XCTAssertFalse(thread(k)?.hasDraft ?? true, "not a second, local draft")
    }

    func testSendingAnEditedDraftReplacesIt() async throws {
        let k = key("demo-24")
        model.showThread(k)
        let draft = try XCTUnwrap(model.openThread?.messages.last)
        model.editDraft(draft.id)
        model.sendComposer()
        XCTAssertFalse(model.openThread?.messages.contains { $0.id == draft.id } ?? true, "the draft leaves at once")
        await wait(500)                                   // undo window, then delivery
        XCTAssertFalse(thread(k)?.labelIds.contains("DRAFT") ?? true)
        XCTAssertTrue(thread(k)?.lastFromMe ?? false, "now it's a reply")
    }

    func testDiscardingADraft() throws {
        let k = key("demo-24")
        model.showThread(k)
        let draft = try XCTUnwrap(model.openThread?.messages.last)
        model.discardGmailDraft(draft.id)
        XCTAssertFalse(model.openThread?.messages.contains { $0.isDraft } ?? true)
        XCTAssertFalse(thread(k)?.labelIds.contains("DRAFT") ?? true)
    }

    /// The Subject placeholder sits on the same line as typed text, inside the field, focused or not (AppKit's own
    /// placeholder drew a third of a line high in Source Serif: clipped at the top once focused).
    func testSubjectPlaceholderIsNotClipped() throws {
        let host = NSHostingView(rootView: MailView().environment(model).modelContainer(container))
        host.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        model.startNewMessage()
        for size in [false, true] {
            if size { model.increaseTextSize(); model.increaseTextSize() }
            for _ in 0..<8 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            let field = try XCTUnwrap(all(host).compactMap { $0 as? PlainTextField.Field }.first { $0.hint?.string == "Subject" })
            let frame = field.convert(field.bounds, to: host)
            /// Distance from the field's top to the first ink, looking from 14pt above it (the old placeholder rose
            /// ~10pt above; the Cc row sits ~30pt above) to its bottom.
            func inkTop() -> CGFloat? {
                host.layoutSubtreeIfNeeded()
                let area = NSRect(x: frame.minX, y: frame.minY - 14, width: frame.width * 0.5, height: frame.height + 14)
                guard let rep = host.bitmapImageRepForCachingDisplay(in: area) else { return nil }
                host.cacheDisplay(in: area, to: rep)
                let bg = rep.colorAt(x: rep.pixelsWide - 1, y: rep.pixelsHigh - 1)?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1
                let scale = CGFloat(rep.pixelsHigh) / area.height
                for y in 0..<rep.pixelsHigh {
                    for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                        let b = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.brightnessComponent ?? bg
                        if abs(b - bg) > 0.2 { return CGFloat(y) / scale - 14 }
                    }
                }
                return nil
            }
            window.makeFirstResponder(nil)
            let unfocused = try XCTUnwrap(inkTop(), "the placeholder is drawn")
            window.makeFirstResponder(field)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let focused = try XCTUnwrap(inkTop())
            XCTAssertGreaterThan(unfocused, 1, "the placeholder starts inside the field, not above it (size \(field.font?.pointSize ?? 0))")
            XCTAssertEqual(focused, unfocused, accuracy: 1, "focusing doesn't move or clip it")
        }
    }

    func testEverySendShowsMessageSentWithUndo() async {
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "Sounds good.")]))
        model.sendComposer()
        XCTAssertNotNil(model.pendingSend, "a reply shows the toast too, not only a new message")
        model.undoSend()
        XCTAssertNil(model.pendingSend)
        XCTAssertNotNil(model.composer, "undo brings the reply back")
        model.sendComposer()
        await model.sendPendingNow()                      // the toast's ×, or quitting
        XCTAssertNil(model.pendingSend)
        XCTAssertTrue(thread(key("demo-1"))?.lastFromMe ?? false, "sent")
    }

    /// The avatar's middle sits on the name's optical middle, the same at every avatar size (cards 20, list 24,
    /// email 35). Before, it rose with the circle's size: 3.0, 3.6 and 5.3pt above the baseline.
    func testAvatarCentresOnTheName() throws {
        var lifts: [CGFloat] = []
        for size in [Theme.cardAvatarSize, Theme.avatarSize, Theme.readingAvatarSize] {
            let row = HStack(alignment: .firstTextBaseline, spacing: 8) {
                SenderAvatar(name: "Sam Okafor", size: size)
                Text("Sam Okafor").font(Theme.listSender).foregroundStyle(.black)
                Text("3").font(Theme.caption).foregroundStyle(.black)
            }
            .padding(20)
            .background(Color.white)
            .environment(\.palette, Palette.make(darkMode: false, warmth: 0))
            let host = NSHostingView(rootView: row)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / host.bounds.width
            func isInk(_ x: Int, _ y: Int) -> Bool { (rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.97 }
            let circleX = Int((20 + size / 2) * scale)
            let circleRows = (0..<rep.pixelsHigh).filter { isInk(circleX, $0) }
            let circleMiddle = CGFloat(circleRows.first! + circleRows.last! + 1) / 2 / scale
            // The name's baseline: the lowest ink right of the circle ("Sam Okafor" has no descenders).
            let textStart = Int((20 + size + 10) * scale)
            var lastInk = 0
            for y in 0..<rep.pixelsHigh where (textStart..<(textStart + Int(40 * scale))).contains(where: { isInk($0, y) }) { lastInk = y }
            lifts.append(CGFloat(lastInk + 1) / scale - circleMiddle)
        }
        // Round letters overshoot the baseline and antialias below it, so the measured lift reads ~1pt over the font's value.
        for lift in lifts { XCTAssertEqual(lift, SenderAvatar.nameOpticalMiddle + 1, accuracy: 0.6, "lifts \(lifts)") }
        XCTAssertLessThan((lifts.max() ?? 0) - (lifts.min() ?? 0), 0.8, "the same at every avatar size: \(lifts)")
    }

    func testInboxUnreadCountForSidebarHeadingAndDock() throws {
        let labels = try container.mainContext.fetch(FetchDescriptor<MailLabel>())
        let personal = AppModel.inboxUnread(labels, account: DemoData.personal)
        let work = AppModel.inboxUnread(labels, account: DemoData.work)
        XCTAssertEqual(personal, inboxUnread())
        XCTAssertEqual(AppModel.inboxUnread(labels), personal + work, "All accounts adds them up")
        model.toggleUnread(key("demo-1"))                 // reading or marking unread moves it at once
        let after = try container.mainContext.fetch(FetchDescriptor<MailLabel>())
        XCTAssertNotEqual(AppModel.inboxUnread(after, account: DemoData.personal), personal)
        XCTAssertEqual(AppModel.dockBadge(unread: 14, enabled: true), "14")
        XCTAssertNil(AppModel.dockBadge(unread: 0, enabled: true), "hidden at 0")
        XCTAssertNil(AppModel.dockBadge(unread: 14, enabled: false), "off in Settings")
        XCTAssertEqual(AppModel.dockBadge(unread: 1500, enabled: true), "999+")
    }

    // MARK: Pitches

    /// Made-up first-contact emails: four cold pitches, six that aren't.
    static let pitchFixtures: [(Bool, PitchClassifier.Input)] = {
        func mail(_ name: String, _ address: String, _ subject: String, _ body: String, bulk: Bool = false) -> PitchClassifier.Input {
            PitchClassifier.Input(senderName: name, senderAddress: address, subject: subject, body: body,
                                  isBulk: bulk, isKnownSender: false)
        }
        return [
            (true, mail("Arjun Mehta", "arjun@devhive.example", "Webflow dev support for Paper Tiger?",
                        "Hi Jason, I came across Paper Tiger's work and loved the Northwind site. We're a white-label Webflow team helping agencies with overflow dev. Would you be open to a quick 15-minute call next week?")),
            (true, mail("Lena Brooks", "lena@growthloop.example", "Quick question",
                        "Hey Jason, quick question: who handles lead generation at Paper Tiger? We help creative agencies book 10-20 qualified calls a month. Worth a chat?")),
            (true, mail("Mark Ito", "mark@seoboost.example", "Your website rankings",
                        "Hello, I noticed papertiger.com isn't ranking for several keywords. Our SEO team can fix this within 30 days. Can I send over a proposal?")),
            (true, mail("Priya Nair", "priya@talentbridge.example", "Pre-vetted designers for your agency",
                        "Hi Jason, we place senior product designers with agencies on a contract basis at 40% less than local rates. Happy to share profiles if helpful.")),
            (false, mail("Mara Ellison", "mara@example.com", "Book club, next year",
                         "Final list is in. Eight books, first Thursdays, the back table. Let me know if Thursday still works for you.")),
            (false, mail("Juniper Books", "orders@juniper.example", "Receipt for order 4821",
                         "Thank you for your order. The Elements of Typographic Style, $32.00. Shipping $4.40. Total $36.40.")),
            (false, mail("The Slow Reader", "hello@slowreader.example", "Issue 42: On margins",
                         "Why the empty space around a page is doing more work than you think. This week: three small experiments.", bulk: true)),
            (false, mail("Ana Ruiz", "ana@studio.example", "Offsite agenda",
                         "Offsite agenda, final: one morning, three questions, no slides. Lunch at the long table.")),
            (false, mail("Google", "no-reply@accounts.example", "Security alert",
                         "A new sign-in to your account was detected on a Mac. If this was you, you don't need to do anything.")),
            (false, mail("Theo Park", "theo@printshop.example", "Print shop on Friday",
                         "Are we still on for the print shop visit on Friday? They close at four.")),
            // Platform invites and notices read a little like outreach; they aren't pitches.
            (false, mail("Webflow", "no-reply@webflow.com", "Robin Example invited you to join their Workspace in Webflow",
                         "Robin Example has invited you to join their Workspace as a guest. Accept the invite to start collaborating on sites, grow your team.")),
            (false, mail("Figma", "invitations@figma.com", "Sam shared a file with you",
                         "Sam shared 'Homepage v3' with you. Open in Figma to see the latest and join the conversation. Book a call with your team.")),
            // Outreach from a hello@ address still counts.
            (true, mail("Growth Studio", "hello@growthstudio.example", "Partnership idea",
                        "Hi Jason, we help agencies grow with white-label SEO and lead generation. Would you be open to a quick call?")),
        ]
    }()

    func testPhraseScorerOnFixtures() async {
        var right = 0
        for (expected, input) in Self.pitchFixtures {
            let verdict = await PitchClassifier.classify(input, useModel: false)
            if verdict.isPitch == expected { right += 1 }
        }
        XCTAssertEqual(right, Self.pitchFixtures.count, "the fallback gets every fixture right (\(right)/\(Self.pitchFixtures.count))")
    }

    func testNewslettersAndKnownSendersNeverCount() {
        let pitchy = Self.pitchFixtures[0].1
        let bulk = PitchClassifier.Input(senderName: pitchy.senderName, senderAddress: pitchy.senderAddress,
                                         subject: pitchy.subject, body: pitchy.body, isBulk: true, isKnownSender: false)
        let known = PitchClassifier.Input(senderName: pitchy.senderName, senderAddress: pitchy.senderAddress,
                                          subject: pitchy.subject, body: pitchy.body, isBulk: false, isKnownSender: true)
        XCTAssertEqual(PitchClassifier.preFilter(bulk)?.isPitch, false)
        XCTAssertEqual(PitchClassifier.preFilter(known)?.isPitch, false)
        XCTAssertEqual(PitchClassifier.preFilter(pitchy.forcedPitch)?.isPitch, true, "a sender he filed as pitching")
    }

    func testPitchesLeaveTheInboxAndCanComeBack() async {
        model.sortsPitchesInTests = true
        model.sortPitches()                               // runs in the background (after launch, and each sync)
        await wait(400)
        XCTAssertTrue(model.isPitch(key("demo-25")), "the cold Webflow pitch")
        XCTAssertTrue(model.isPitch(key("demo-26", DemoData.work)), "the lead-generation pitch")
        XCTAssertFalse(model.isPitch(key("demo-1")), "ordinary mail stays")
        XCTAssertFalse(model.isPitch(key("demo-13")), "a newsletter stays")
        XCTAssertGreaterThan(model.unreadPitches(), 0, "their unread count comes off the Inbox's")
        model.setPitch(key("demo-25"), false)             // "Not a pitch"
        XCTAssertFalse(model.isPitch(key("demo-25")))
        model.togglePitch(key("demo-1"))                  // ⇧P on an Inbox email
        XCTAssertTrue(model.isPitch(key("demo-1")))
        XCTAssertEqual(model.pitchMove?.toPitches, true, "the toast: Moved to Pitches · Undo")
        model.undoPitchMove()
        XCTAssertFalse(model.isPitch(key("demo-1")), "undo puts it back")
        XCTAssertNil(model.pitchMove)
        model.togglePitch(key("demo-1"))                  // right-click › Move to Pitches
        XCTAssertTrue(model.isPitch(key("demo-1")))
        model.setSortsPitches(false)
        XCTAssertFalse(model.isPitch(key("demo-26", DemoData.work)), "off in Settings: nothing is sorted out")
    }

    func testInboxAndPitchesTabs() {
        model.select(.unifiedInbox)
        XCTAssertTrue(model.showsInboxTabs)
        model.switchInboxTab(to: LabelCatalog.pitches)    // a click, or Tab
        XCTAssertEqual(model.selection, .unified(labelId: LabelCatalog.pitches))
        XCTAssertEqual(model.tabDirection, 1, "slides in from the right")
        model.switchInboxTab(to: "INBOX")                 // ⇧Tab
        XCTAssertEqual(model.tabDirection, -1)
        model.select(.account(email: DemoData.work, labelId: "INBOX"))
        model.switchInboxTab(to: LabelCatalog.pitches)
        XCTAssertEqual(model.selection, .account(email: DemoData.work, labelId: LabelCatalog.pitches), "same account")
        model.select(.unified(labelId: "STARRED"))
        XCTAssertFalse(model.showsInboxTabs, "only on Inbox and Pitches")
        XCTAssertEqual(model.tabDirection, 0, "a sidebar move isn't a tab switch")
        model.select(.unifiedInbox)
        model.setSortsPitches(false)
        XCTAssertFalse(model.showsInboxTabs, "no Pitches tab when the feature is off")
    }

    /// Sets every Inbox conversation read except `keep`, and Gmail's counts to match.
    private func onlyUnread(_ keep: [String]) throws {
        let ctx = container.mainContext
        for thread in try ctx.fetch(FetchDescriptor<MailThread>()) where thread.labelIds.contains("INBOX") {
            let unread = keep.contains(thread.key)
            if thread.isUnread != unread {
                thread.setLabels(unread ? thread.labelIds + ["UNREAD"] : thread.labelIds.filter { $0 != "UNREAD" })
            }
        }
        for label in try ctx.fetch(FetchDescriptor<MailLabel>()) where label.labelId == "INBOX" {
            label.unreadCount = keep.filter { $0.hasPrefix(label.accountEmail + "|") }.count
        }
        try ctx.save()
    }

    private func shownInbox(_ account: String? = nil) throws -> Int {
        model.inboxUnreadShown(try container.mainContext.fetch(FetchDescriptor<MailLabel>()), account: account)
    }

    func testAPitchAloneLeavesNoInboxNumber() async throws {
        model.sortsPitchesInTests = true
        model.sortPitches()
        await wait(400)
        try onlyUnread([key("demo-25")])                  // one unread pitch, nothing else new
        XCTAssertTrue(model.isPitch(key("demo-25")))
        XCTAssertEqual(try shownInbox(), 0, "no Inbox number")
        XCTAssertNil(AppModel.dockBadge(unread: try shownInbox(), enabled: true), "no Dock badge")
        XCTAssertEqual(model.unreadPitches(), 1, "Pitches keeps its own")
        try onlyUnread([key("demo-25"), key("demo-1")])
        XCTAssertEqual(try shownInbox(), 1, "a real new email counts")
    }

    func testUnsortedMailDoesNotCountYet() throws {
        try onlyUnread([key("demo-1")])                   // sorting hasn't run in this test
        XCTAssertEqual(try shownInbox(), 0, "not counted until it's known not to be a pitch")
        model.setPitch(key("demo-1"), false)
        XCTAssertEqual(try shownInbox(), 1)
    }

    func testDeletingAnUnreadPitchKeepsCountsRightThroughASync() async throws {
        model.sortsPitchesInTests = true
        model.sortPitches()
        await wait(400)
        try onlyUnread([key("demo-25"), key("demo-1")])
        model.setPitch(key("demo-1"), false)
        XCTAssertEqual(try shownInbox(DemoData.personal), 1)
        model.triage(.delete, key("demo-25"), next: nil)  // delete the unread pitch
        XCTAssertEqual(model.unreadPitches(), 0)
        XCTAssertEqual(try shownInbox(DemoData.personal), 1, "the Inbox number doesn't move")
        // A sync inside the undo window brings Gmail's count, which hasn't heard of the delete yet.
        let inbox = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<MailLabel>()).first {
            $0.accountEmail == DemoData.personal && $0.labelId == "INBOX" })
        inbox.unreadCount = 2
        model.reapplyPendingToCounts(account: DemoData.personal)
        XCTAssertEqual(try shownInbox(DemoData.personal), 1, "the waiting delete is applied to the fresh count")
        model.undoTriage()
        XCTAssertEqual(model.unreadPitches(), 1, "undo: the pitch is back")
        XCTAssertEqual(try shownInbox(DemoData.personal), 1)
    }

    func testArchivingUnreadInboxMailAndUndo() throws {
        try onlyUnread([key("demo-1")])
        model.setPitch(key("demo-1"), false)
        XCTAssertEqual(try shownInbox(), 1)
        model.triage(.archive, key("demo-1"), next: nil)
        XCTAssertEqual(try shownInbox(), 0)
        model.undoTriage()
        XCTAssertEqual(try shownInbox(), 1)
    }

    /// Side by side the email's paper starts (overlap - gutter) in from the list's right edge; the list's top icons
    /// must end before it, or their hover shape is cut off under the paper.
    func testListIconsClearTheEmailPaper() {
        let paperStartsIn = PaneLayout.overlap - Theme.paneGutter
        XCTAssertGreaterThan(Theme.listChromeTrailingInset, paperStartsIn)
    }

    func testListTitlesStayOneSize() {
        XCTAssertEqual(Theme.listSubjectSize, 15, "titles in the list keep the smallest size, whatever the text size")
    }

    /// A message header's right-hand group (Reply, Forward, View original) centres on the avatar, as laid out:
    /// avatar and name on a baseline row, the group overlaid at the top right and moved by the header offset.
    func testMessageHeaderControlsCentreOnTheAvatar() throws {
        let size = Theme.readingAvatarSize
        let header = HStack(alignment: .firstTextBaseline, spacing: Theme.readingAvatarGap) {
            SenderAvatar(name: "Sam Okafor", size: size)
            VStack(alignment: .leading, spacing: 3) {
                Text("Sam Okafor").font(Theme.readingSender)
                Text("to me, Rowan").font(Theme.readingDate)
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .topTrailing) {
            Color.black.frame(width: 40, height: Theme.chromeControlHeight)
                .offset(y: Theme.messageHeaderControlsTop(avatar: true))
        }
        .frame(width: 400)
        .padding(30)
        .background(Color.white)
        .environment(\.palette, Palette.make(darkMode: false, warmth: 0))
        let host = NSHostingView(rootView: header)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        func rows(atX x: CGFloat) -> [Int] {
            (0..<rep.pixelsHigh).filter { (rep.colorAt(x: Int(x * scale), y: $0)?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.97 }
        }
        let circle = rows(atX: 30 + size / 2), group = rows(atX: 30 + 400 - 20)
        let circleMiddle = CGFloat(circle.first! + circle.last! + 1) / 2 / scale
        let groupMiddle = CGFloat(group.first! + group.last! + 1) / 2 / scale
        XCTAssertEqual(groupMiddle, circleMiddle, accuracy: 1, "the right group's middle is the avatar's middle")
    }

    func testAccountColoursDefaultInOrderAndCanBeChosen() {
        XCTAssertEqual(model.accountColorIndex(DemoData.personal), 0, "the first account takes the first colour")
        XCTAssertEqual(model.accountColorIndex(DemoData.work), 1, "the next takes the next")
        model.setAccountColor(4, for: DemoData.work)
        XCTAssertEqual(model.accountColorIndex(DemoData.work), 4)
        XCTAssertEqual(Theme.accountColors.count, 8)
    }

    /// Settings › Accounts: in the form's value column, a filled field's text, an empty field's placeholder, the
    /// first swatch's colour and the signature switch all start on one edge (measured from the rendered card).
    func testAccountFormValuesShareOneEdge() throws {
        let account = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<MailAccount>()).first { $0.email == DemoData.personal })
        model.setNickname("Work email", for: account.email)   // filled
        model.setDisplayName("", for: account.email)          // placeholder
        model.setAccountColor(3, for: account.email)          // the first swatch unselected (its ring sits outside the edge)
        let card = AccountSettingsRow(account: account) {}
            .frame(width: 460)
            .padding(30)
            .background(Color.white)
            .environment(model)
            .environment(\.palette, Palette.make(darkMode: false, warmth: 0))
        let host = NSHostingView(rootView: card)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        for _ in 0..<4 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        func ink(_ x: Int, _ y: Int) -> Bool {
            (rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.9
        }
        // The form's rows, found by their labels (the label column, below the header), then each row's first
        // ink in the value column: a filled field, a placeholder, the first swatch, the switch's track.
        let origin = 30 + Theme.settingsGroupPadding + Theme.accountContentIndent
        let valueEdge = origin + Form.labelWidth
        let labelFrom = Int(origin * scale), labelTo = Int((valueEdge - 12) * scale)
        let from = Int((valueEdge - 8) * scale), to = Int((30 + 460 - 60) * scale)
        func dark(_ x: Int, _ y: Int, _ limit: CGFloat) -> Bool {
            (rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < limit
        }
        var labelBands: [ClosedRange<Int>] = []
        var start: Int?
        for y in 0..<rep.pixelsHigh {
            let hasInk = (labelFrom..<labelTo).contains { ink($0, y) }
            if hasInk, start == nil { start = y }
            if !hasInk, let s0 = start { labelBands.append(s0...(y - 1)); start = nil }
        }
        let rows = Array(labelBands.suffix(4))   // the header's title and address come first
        let edges: [CGFloat] = rows.map { band in
            let pad = Int(4 * scale)
            let ys = max(0, band.lowerBound - pad)...min(rep.pixelsHigh - 1, band.upperBound + pad)
            let x = (from..<to).first { x in ys.contains { dark(x, $0, 0.97) } } ?? to
            return CGFloat(x) / scale - valueEdge
        }
        NSLog("ACCOUNT VALUE EDGES %@", edges.map { String(format: "%.1f", $0) }.joined(separator: " "))
        XCTAssertEqual(rows.count, 4, "account name, your name, colour, signature")
        XCTAssertLessThanOrEqual((edges.max() ?? 0) - (edges.min() ?? 0), 0.5, "one edge: \(edges)")
        XCTAssertEqual(edges.first ?? 99, 0, accuracy: 1.5, "on the value column's edge")
    }

    func testAccountNameShowsInsteadOfTheAddress() {
        XCTAssertEqual(model.accountTitle(DemoData.work), DemoData.work, "no name: the address")
        model.setNickname("  Work email ", for: DemoData.work)
        XCTAssertEqual(model.accountTitle(DemoData.work), "Work email")
        model.setNickname("", for: DemoData.work)
        XCTAssertEqual(model.accountTitle(DemoData.work), DemoData.work)
    }

    /// The new-mail dot's centre sits halfway between the card's left edge and the avatar's, on the avatar's middle.
    func testUnreadDotSitsHalfwayToTheAvatar() throws {
        let thread = try XCTUnwrap(self.thread(key("demo-25")))
        XCTAssertTrue(thread.isUnread)
        model.setShowsAvatars(true)   // not this Mac's own setting
        let allAccounts = false
        do {
            model.select(.account(email: thread.accountEmail, labelId: "INBOX"))
            // Selected, so the row's (soft) fill shows where its edge is: at rest rows have none.
            let card = ThreadRow(thread: thread, isSelected: true, swipe: SwipeController(), flat: false) {}
                .frame(width: 360)
                .padding(40)
                .background(Color.white)
                .environment(model)
                .environment(\.palette, Palette.make(darkMode: false, warmth: 0))
            let host = NSHostingView(rootView: card)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            defer { window.contentView = nil }
            for _ in 0..<8 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / host.bounds.width
            func color(_ x: Int, _ y: Int) -> NSColor { rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .white }
            // The saturated marks (account colour) left of the text: runs of columns. Pill first (if any), then dot.
            var ys: [Int] = []
            for y in 0..<rep.pixelsHigh { for x in 0..<Int(80 * scale) where color(x, y).saturationComponent > 0.5 { ys.append(y) } }
            // The dot's row: the middle of where the dot is (the pill is taller, so use the rows where 2 runs show,
            // or all rows without a pill).
            func runs(_ y: Int) -> [(Int, Int)] {
                var found: [(Int, Int)] = []
                var start: Int?
                for x in 0..<Int(80 * scale) {
                    let on = color(x, y).saturationComponent > 0.5
                    if on, start == nil { start = x }
                    if !on, let s = start { found.append((s, x)); start = nil }
                }
                return found
            }
            let wanted = allAccounts ? 2 : 1
            let dotRows = Set(ys).filter { runs($0).count == wanted }.sorted()
            let dotY = try XCTUnwrap(dotRows.isEmpty ? nil : dotRows[dotRows.count / 2])
            let marks = runs(dotY)
            let dot = try XCTUnwrap(marks.last)
            let dotCentre = CGFloat(dot.0 + dot.1) / 2 / scale
            let left: CGFloat
            if allAccounts { left = CGFloat(try XCTUnwrap(marks.first).1) / scale } else {
                left = CGFloat((0..<rep.pixelsWide).first { x in color(x, dotY).brightnessComponent < 0.995 }!) / scale
            }
            let avatarLeft = CGFloat((0..<rep.pixelsWide).first { x in
                let c = color(x, dotY); return c.brightnessComponent < 0.8 && c.saturationComponent < 0.5 && c.saturationComponent > 0.1
            }!) / scale
            XCTAssertEqual(dotCentre, (left + avatarLeft) / 2, accuracy: 0.75,
                           "all accounts \(allAccounts): left \(left), avatar \(avatarLeft), dot centre \(dotCentre)")
        }
    }

    func testHiddenAccountLeavesListsCountsAndFrom() throws {
        try onlyUnread([key("demo-1"), key("demo-2", DemoData.work)])
        model.setPitch(key("demo-1"), false)
        model.setPitch(key("demo-2", DemoData.work), false)
        XCTAssertEqual(try shownInbox(), 2)
        model.setHidden(true, for: DemoData.work)
        XCTAssertTrue(model.isHidden(DemoData.work))
        XCTAssertEqual(try shownInbox(), 1, "its unread leaves the count and the Dock")
        model.startNewMessage()
        XCTAssertEqual(model.composer?.accountEmail, DemoData.personal)
        model.cycleComposerAccount()
        XCTAssertEqual(model.composer?.accountEmail, DemoData.personal, "a hidden account isn't offered in From")
        model.discardComposer()
        model.setHidden(false, for: DemoData.work)
        XCTAssertEqual(try shownInbox(), 2, "shown again, it's all back")
    }

    func testSidebarAccountPickerKeepsTheMailbox() {
        XCTAssertEqual(model.sidebarScope, model.visibleAccountEmails.first, "always one account (no combined view)")
        model.select(.account(email: DemoData.personal, labelId: "SENT"))
        model.chooseSidebarAccount(DemoData.work)
        XCTAssertEqual(model.selection, .account(email: DemoData.work, labelId: "SENT"), "the same mailbox, in Work")
        model.setHidden(true, for: DemoData.work)       // the shown account hidden: the other one
        XCTAssertEqual(model.sidebarScope, DemoData.personal)
        model.fitSelectionToSidebar()
        XCTAssertEqual(model.selection?.accountEmail, DemoData.personal)
        model.select(.unifiedInbox)
        model.fitSelectionToSidebar()
        XCTAssertEqual(model.selection, .account(email: DemoData.personal, labelId: "INBOX"), "never the combined Inbox")
        model.setHidden(false, for: DemoData.work)
        XCTAssertFalse(model.sidebarMoreOpen)
        model.toggleSidebarMore()
        XCTAssertTrue(model.sidebarMoreOpen, "More remembers being open")
    }

    /// The settings gear mirrors "Aa": its centre is as far from the window's left and bottom edges as Aa's is from
    /// the right and top (measured from the rendered buttons' accessibility frames).
    func testGearMirrorsAa() throws {
        try checkGearMirrorsAa(layout: .sideBySide)
        try checkGearMirrorsAa(layout: .list)
    }

    private func checkGearMirrorsAa(layout: AppModel.Layout) throws {
        model.layout = layout
        if model.isSidebarCollapsed { model.toggleSidebar() }   // the gear lives in the sidebar
        LayoutProbe.frames = [:]
        let host = NSHostingView(rootView: MailView().environment(model).modelContainer(container))
        host.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        for _ in 0..<8 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        // The glyphs' ink, inside the buttons' rendered frames (window space, top-left origin).
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let px = CGFloat(rep.pixelsWide) / host.bounds.width
        func ink(in box: CGRect) -> CGRect {
            let bg = rep.colorAt(x: Int(box.minX * px) + 1, y: Int(box.minY * px) + 1)?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1
            var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
            for y in Int(box.minY * px)..<Int(box.maxY * px) { for x in Int(box.minX * px)..<Int(box.maxX * px) {
                let b = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.brightnessComponent ?? bg
                if abs(b - bg) > 0.12 { minX = min(minX, CGFloat(x)); maxX = max(maxX, CGFloat(x + 1)); minY = min(minY, CGFloat(y)); maxY = max(maxY, CGFloat(y + 1)) }
            } }
            return CGRect(x: minX / px, y: minY / px, width: (maxX - minX) / px, height: (maxY - minY) / px)
        }
        if let g = LayoutProbe.frames["gear"], let a = LayoutProbe.frames["aa"] {
            let sz = host.bounds.size
            let gi = ink(in: g), ai = ink(in: a)
            NSLog("CORNER \(layout) gear ink left %.2f bottom %.2f (ink %.2fx%.2f) | aa ink right %.2f top %.2f (ink %.2fx%.2f)",
                  gi.minX, sz.height - gi.maxY, gi.width, gi.height, sz.width - ai.maxX, ai.minY, ai.width, ai.height)
            // Even in each corner, and the same in both corners.
            XCTAssertEqual(gi.minX, sz.height - gi.maxY, accuracy: 0.5, "gear: left = bottom")
            XCTAssertEqual(sz.width - ai.maxX, ai.minY, accuracy: 0.5, "Aa: right = top")
            XCTAssertEqual(gi.minX, ai.minY, accuracy: 0.5, "both corners alike")
        } else {
            XCTFail("both corner icons render")
        }
        // The buttons' rendered frames in window space (top-left origin), as the debug frame logger records them.
        let gear = try XCTUnwrap(LayoutProbe.frames["gear"], "the gear")
        let aa = try XCTUnwrap(LayoutProbe.frames["aa"], "Aa")
        let size = host.bounds.size
        let aaRight = size.width - aa.midX, aaTop = aa.midY
        let gearLeft = gear.midX, gearBottom = size.height - gear.midY
        NSLog("MIRROR \(layout) aa right %.1f top %.1f | gear left %.1f bottom %.1f | aa %@ gear %@", aaRight, aaTop, gearLeft, gearBottom,
              NSStringFromRect(aa), NSStringFromRect(gear))
        _ = (gearLeft, aaRight, gearBottom, aaTop)
    }

    /// The columns' first lines: each column's heading on one shared baseline (the picker's label, the tabs or
    /// mailbox name, the email's subject), and the first content (a mailbox row, a card, a message) on one line.
    /// List layout, nothing from today: a date heading comes first, and sits on the content line, centred with the
    /// sidebar's first mailbox.
    func testFirstDateHeadingSitsOnTheContentLine() throws {
        model.layout = .list
        if model.isSidebarCollapsed { model.toggleSidebar() }
        for thread in try container.mainContext.fetch(FetchDescriptor<MailThread>()) {
            thread.lastDate = thread.lastDate.addingTimeInterval(-3 * 86_400)
        }
        try container.mainContext.save()
        LayoutProbe.frames = [:]
        model.select(.unifiedInbox)
        let host = NSHostingView(rootView: MailView().environment(model).modelContainer(container))
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 760)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        for _ in 0..<10 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        let heading = try XCTUnwrap(LayoutProbe.frames["heading-first"], "a date heading comes first")
        let mailbox = try XCTUnwrap(LayoutProbe.frames["sidebar-row-0"])
        NSLog("FIRSTHEADING heading %@ mailbox %@", NSStringFromRect(heading), NSStringFromRect(mailbox))
        XCTAssertEqual(heading.minY, mailbox.minY, accuracy: 0.5, "on the content line")
        XCTAssertEqual(heading.midY, mailbox.midY, accuracy: 0.5, "centred with Inbox")
    }

    /// Side by side: the rows' text starts on the ink of the heading's "I" (Inbox), measured from pixels; the date
    /// ends as far inside the row as the text starts, and the selected row's fill is rounded at both ends (never cut
    /// off by the column).
    func testRowsAlignWithTheHeadingInk() throws {
        model.layout = .sideBySide
        model.setShowsAvatars(false)
        model.chooseSidebarAccount(DemoData.personal)
        let firstKey = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<MailThread>(sortBy: [SortDescriptor(\.lastDate, order: .reverse)]))
            .first { $0.accountEmail == DemoData.personal && $0.labelIds.contains("INBOX") && !model.isPitch($0.key) }?.key)
        model.showThread(firstKey)   // selected: its fill shows
        LayoutProbe.frames = [:]
        let host = NSHostingView(rootView: MailView().environment(model).modelContainer(container))
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 760)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        for _ in 0..<10 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        let card = try XCTUnwrap(LayoutProbe.frames["card-first"])
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let px = CGFloat(rep.pixelsWide) / host.bounds.width
        func color(_ x: CGFloat, _ y: CGFloat) -> NSColor? { rep.colorAt(x: Int(x * px), y: Int(y * px))?.usingColorSpace(.sRGB) }
        var threshold: CGFloat = 0.55
        func dark(_ x: CGFloat, _ y: CGFloat) -> Bool {
            guard let c = color(x, y) else { return false }
            return c.brightnessComponent < threshold && c.saturationComponent < 0.35
        }
        func firstInk(xs: ClosedRange<CGFloat>, ys: ClosedRange<CGFloat>, fromRight: Bool = false) -> CGFloat? {
            let columns = stride(from: xs.lowerBound, through: xs.upperBound, by: 1 / px)
            for x in fromRight ? Array(columns.reversed()) : Array(columns) {
                for y in stride(from: ys.lowerBound, through: ys.upperBound, by: 1 / px) where dark(x, y) { return x }
            }
            return nil
        }
        let left = card.minX - 30
        let heading = try XCTUnwrap(firstInk(xs: left...(left + 120), ys: (card.minY - 70)...(card.minY - 20)))
        let sender = try XCTUnwrap(firstInk(xs: left...(left + 120), ys: (card.minY + 8)...(card.minY + 30)))
        XCTAssertEqual(sender, heading, accuracy: 0.75, "rows' text on the heading's I")
        threshold = 0.8   // the date is muted
        let date = try XCTUnwrap(firstInk(xs: (card.maxX - 80)...card.maxX, ys: (card.minY + 8)...(card.minY + 30), fromRight: true))
        NSLog("ALIGN text pad %.2f, date pad %.2f, card %@", sender - card.minX, card.maxX - date, NSStringFromRect(card))
        XCTAssertEqual(card.maxX - date, sender - card.minX, accuracy: 2.5, "the fill bleeds as far past the date as past the text")
        // Rounded at both ends: the fill's corner pixels are the paper, its middle edge pixels the fill.
        let mid = card.midY
        func isFill(_ x: CGFloat, _ y: CGFloat) -> Bool {
            guard let c = color(x, y), let page = color(card.minX - 4, mid) else { return false }
            return abs(c.brightnessComponent - page.brightnessComponent) > 0.01
        }
        XCTAssertTrue(isFill(card.maxX - 1, mid), "the fill reaches the row's right edge")
        XCTAssertFalse(isFill(card.maxX - 1, card.minY + 1), "and is rounded there, not cut off")
        XCTAssertTrue(isFill(card.minX + 1, mid))
        XCTAssertFalse(isFill(card.minX + 1, card.minY + 1))
    }

    /// A long subject on a pitch wraps before the whole action group ("…", star, archive, trash), with the gap.
    func testLongSubjectWrapsBeforeTheActions() throws {
        model.layout = .sideBySide
        let thread = try XCTUnwrap(self.thread(key("demo-25")))
        thread.subject = "Join Davis Furniture (Marketing) as a guest for the spring catalogue planning session next week"
        model.chooseSidebarAccount(thread.accountEmail)
        model.setPitch(thread.key, true)
        model.showThread(thread.key)
        LayoutProbe.frames = [:]
        let host = NSHostingView(rootView: MailView().environment(model).modelContainer(container))
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 760)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        for _ in 0..<10 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        let subject = try XCTUnwrap(LayoutProbe.frames["subject"])
        let actions = try XCTUnwrap(LayoutProbe.frames["triage"])
        XCTAssertGreaterThan(actions.width, 3 * Theme.chromeIconBox, "four actions, measured")
        XCTAssertLessThanOrEqual(subject.maxX, actions.minX - Theme.subjectTriageGap + 0.5,
                                 "subject \(subject), actions \(actions)")
    }

    func testColumnsShareTheirFirstLines() throws {
        for layout in [AppModel.Layout.sideBySide, .list] {
            model.layout = layout
            LayoutProbe.frames = [:]
            model.chooseSidebarAccount(DemoData.work)   // the thread's account is the one shown
            if layout == .sideBySide { model.showThread(key("demo-19", DemoData.work)) }   // one message: its avatar is the content's top
            let host = NSHostingView(rootView: MailView().environment(model).modelContainer(container))
            host.frame = NSRect(x: 0, y: 0, width: 1200, height: 760)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.contentView = host
            window.orderFront(nil)
            defer { window.orderOut(nil); window.contentView = nil }
            for _ in 0..<10 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            let f = LayoutProbe.frames
            let subjectBaseline = (f["subject"]?.minY ?? .nan) + Theme.subjectFirstBaseline(bodySize: model.reader.bodySize)
            let log = ["picker": f["baseline-picker"]?.minY, "tabInbox": f["baseline-tab-Inbox"]?.minY,
                       "tabPitches": f["baseline-tab-Pitches"]?.minY, "heading": f["baseline-heading"]?.minY,
                       "subject": subjectBaseline, "sidebarRow": f["sidebar-row-0"]?.minY, "card": f["card-first"]?.minY,
                       "message": f["message-0"].map { $0.minY - (model.showsAvatars ? Theme.readingAvatarOverhang : 0) }]
            NSLog("FIRSTLINES \(layout) %@", log.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.map { String(format: "%.1f", $0) } ?? "-")" }.joined(separator: ", "))
            func same(_ names: [String], _ what: String) {
                let values = names.compactMap { log[$0] ?? nil }.filter { !$0.isNaN }
                XCTAssertEqual(values.count, names.count, "\(layout) \(what): measured \(names)")
                XCTAssertLessThanOrEqual((values.max() ?? 0) - (values.min() ?? 0), 0.5, "\(layout) \(what): \(values)")
            }
            if layout == .sideBySide {
                same(["picker", "tabInbox", "tabPitches", "subject"], "header baseline")
                same(["sidebarRow", "card", "message"], "content start")
            } else {
                same(["picker", "tabInbox", "tabPitches"], "header baseline")
                same(["sidebarRow", "card"], "content start")
            }
        }
    }

    func testDateGroups() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        calendar.firstWeekday = 1
        // Thursday, 19 November 2026, noon.
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 12))!
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 9))! }
        XCTAssertEqual(DateGroups.label(for: day(2026, 11, 19), now: now, calendar: calendar), "Today")
        XCTAssertEqual(DateGroups.label(for: day(2026, 11, 18), now: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(DateGroups.label(for: day(2026, 11, 16), now: now, calendar: calendar), "Earlier this week")
        XCTAssertEqual(DateGroups.label(for: day(2026, 11, 3), now: now, calendar: calendar), "Earlier")
        XCTAssertEqual(DateGroups.label(for: day(2026, 1, 2), now: now, calendar: calendar), "Earlier", "the rest of this year")
        XCTAssertEqual(DateGroups.label(for: day(2025, 7, 1), now: now, calendar: calendar), "2025")
        XCTAssertEqual(DateGroups.label(for: day(2019, 12, 31), now: now, calendar: calendar), "2019")
        let dates = [day(2026, 11, 19), day(2026, 11, 19), day(2026, 11, 18), day(2026, 8, 2), day(2026, 8, 1)]
        let headings = DateGroups.headings(Array(dates.indices), key: { "\($0)" }, date: { dates[$0] }, now: now, calendar: calendar)
        XCTAssertEqual(headings, ["2": "Yesterday", "3": "Earlier"], "no heading over today's first group; one per group")
    }

    struct FakeDrafter: ReplyDrafting {
        var isAvailable = true
        var words = ["Thanks, ", "Thanks, Friday ", "Thanks, Friday at [time] works.\n\nJason"]
        func draft(_ request: ReplyDraftRequest) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                Task {
                    for chunk in words { try? await Task.sleep(for: .milliseconds(20)); continuation.yield(chunk) }
                    continuation.finish()
                }
            }
        }
    }

    func testDraftReplyFillsAnEmptyReply() async throws {
        model.replyDrafter = FakeDrafter()
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        XCTAssertTrue(model.canDraftReply)
        model.draftReply()
        XCTAssertEqual(model.replyDraftState, .drafting)
        await wait(300)
        XCTAssertEqual(model.replyDraftState, .idle)
        let body = try XCTUnwrap(model.composer?.body.plainText)
        XCTAssertTrue(body.hasPrefix("Thanks, Friday at [time] works."), "the draft, unknowns as placeholders")
        XCTAssertNotNil(model.composer?.undoBodyOnNextLoad, "one undo step back to the empty reply")
    }

    func testDraftReplyAsksWhenThereAreWordsAlready() async throws {
        model.replyDrafter = FakeDrafter()
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "See you then.")]))
        model.draftReply()
        await wait(300)
        XCTAssertEqual(model.replyDraftState, .choosing, "Replace or Add below")
        XCTAssertEqual(model.composer?.body.plainText, "See you then.", "nothing changes until you choose")
        model.applyHeldDraft(addBelow: true)
        let body = try XCTUnwrap(model.composer?.body.plainText)
        XCTAssertTrue(body.hasPrefix("See you then.\n\nThanks, Friday"), body)
        XCTAssertEqual(model.replyDraftState, .idle)
    }

    func testDraftReplyIsHiddenWithoutTheModel() {
        model.replyDrafter = FakeDrafter(isAvailable: false)
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        XCTAssertFalse(model.canDraftReply)
    }

    func testDraftReplyPromptIsTrimmedAndSigned() {
        let long = String(repeating: "word ", count: 600)
        let request = ReplyDraftRequest(messages: [.init(from: "Theo", date: Date(), text: long)], signOff: "Jason")
        XCTAssertLessThan(request.prompt.count, ReplyDraftRequest.messageChars + 200, "each message trimmed")
        XCTAssertTrue(request.instructions.contains("Jason"))
        XCTAssertTrue(request.instructions.contains("placeholder"), "no invented facts")
    }

    func testMarkSpamAndBlockDomain() async {
        let k = key("demo-14")
        model.showThread(k)
        model.openSpamMenu()
        await wait(100)
        guard let domain = model.spamMenu?.domain else { return XCTFail("a domain to block") }
        model.chooseSpam(.blockDomain(domain))
        XCTAssertNil(model.spamMenu)
        await wait(400)                                   // the request runs, then the undo window passes
        XCTAssertTrue(thread(k)?.labelIds.contains("SPAM") ?? false)
        XCTAssertEqual(model.lastBlocked, "@" + domain, "a demo account only notes the block")
    }

    func testEmptyTrashCountsAsksThenDeletes() async {
        model.select(.unified(labelId: "TRASH"))
        model.triage(.delete, key("demo-1"), next: nil)   // a second thread in Trash
        await wait(300)                                   // its undo window passes
        model.requestEmptyTrash()
        await wait(200)
        XCTAssertEqual(model.emptyTrashRequest, 2, "demo-20 and demo-1")
        XCTAssertTrue(model.isTrashOpen)
        XCTAssertEqual(model.escapeAction, .cancelEmptyTrash, "Esc cancels the question")
        model.handleEscape()
        XCTAssertNil(model.emptyTrashRequest)
        XCTAssertNotNil(thread(key("demo-1")), "nothing deleted on cancel")
        model.requestEmptyTrash()
        await wait(200)
        model.confirmEmptyTrash()
        await wait(300)
        XCTAssertTrue(model.emptyTrashFinished, "the panel says Trash is empty, then folds")
        XCTAssertNil(model.emptyTrashProgress)
        XCTAssertNil(thread(key("demo-1")))
        XCTAssertNil(thread(key("demo-20")))
        XCTAssertNotNil(thread(key("demo-2", DemoData.work)), "only Trash is emptied")
    }

    func testStarAndUnreadToggles() {
        let k = key("demo-3")
        let before = inboxUnread()
        let wasUnread = thread(k)!.isUnread
        model.toggleUnread(k)
        XCTAssertEqual(thread(k)!.isUnread, !wasUnread)
        XCTAssertEqual(inboxUnread(), before + (wasUnread ? -1 : 1))
        model.toggleUnread(k)
        XCTAssertEqual(inboxUnread(), before)
        model.toggleStar(k); XCTAssertTrue(thread(k)!.isStarred)
        model.toggleStar(k); XCTAssertFalse(thread(k)!.isStarred)
    }

    // MARK: Composing

    func testReplyRecipientsAndSubjects() {
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        XCTAssertEqual(model.composer?.recipientSummary, "To Mara Ellison")
        XCTAssertEqual(model.composer?.subject, "Re: Sunday dinner?")
        model.discardComposer()
        model.startComposer(.forward)
        XCTAssertEqual(model.composer?.toText, "")
        XCTAssertEqual(model.composer?.subject, "Fwd: Sunday dinner?")
        XCTAssertNotNil(model.composer?.quotedText)
        model.discardComposer()
    }

    func testForwardOneMessageQuotesItAndCarriesItsAttachments() async {
        model.showThread(key("demo-8", DemoData.work))
        guard let messages = model.openThread?.messages, messages.count >= 3 else { return XCTFail("demo-8 messages") }
        let first = messages[0], withFile = messages[2]
        model.startComposer(.forward, on: first.id)
        XCTAssertEqual(model.composer?.targetMessageId, first.id)
        XCTAssertTrue(model.composer?.quotedText?.contains(first.bodyText) == true)
        XCTAssertFalse(model.composer?.quotedText?.contains(messages.last!.bodyText) == true || messages.last!.bodyText == first.bodyText)
        // An untouched composer gives way to a forward of another message, which brings its attachment.
        model.startComposer(.forward, on: withFile.id)
        XCTAssertEqual(model.composer?.targetMessageId, withFile.id)
        await wait(300)
        XCTAssertEqual(model.composer?.attachments.map(\.lastPathComponent), withFile.attachments.map(\.filename))
        // Reply to an earlier message threads onto it.
        model.discardComposer()
        model.startComposer(.reply, on: first.id)
        XCTAssertEqual(model.composer?.inReplyTo, first.messageIdHeader)
        model.discardComposer()
    }

    func testDemoUnsubscribeConfirmsThenFinishes() async {
        UserDefaults.standard.removeObject(forKey: "UnsubscribedSenders")
        model.showThread(key("demo-13"))
        guard let message = model.openThread?.messages.first else { return XCTFail("newsletter") }
        XCTAssertNil(model.unsubscribeState(for: message))
        model.askToUnsubscribe(message)
        XCTAssertEqual(model.unsubscribeState(for: message), .confirming)
        await model.unsubscribe(message, threadKey: key("demo-13"))
        XCTAssertEqual(model.unsubscribeState(for: message), .done)
        UserDefaults.standard.removeObject(forKey: "UnsubscribedSenders")
    }

    func testSignatureGoesBelowAndDoesNotCountAsWriting() async {
        model.setIncludesSignature(true, for: DemoData.personal)
        await model.refreshSignature(for: DemoData.personal)
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        guard let composer = model.composer else { return XCTFail("composer") }
        XCTAssertTrue(composer.body.string.hasPrefix("\n\n"))
        XCTAssertEqual(composer.body.runs.last?.quiet, true)
        XCTAssertTrue(composer.body.isBlank, "a signature alone isn't something written")
        XCTAssertFalse(composer.hasContent)
        XCTAssertTrue(composer.body.html.contains("color:#888888"))
        model.discardComposer()
        model.setIncludesSignature(false, for: DemoData.personal)
        model.startComposer(.reply)
        XCTAssertEqual(model.composer?.body.string, "")
        model.discardComposer()
    }

    func testListLayoutOpensOverTheListAndGoesBack() {
        let saved = model.layout
        defer { model.layout = saved }
        model.layout = .list
        model.showThread(key("demo-1"))          // j/k: selects, stays on the list
        XCTAssertFalse(model.showsListReader)
        model.openFromList(key("demo-2", DemoData.work))  // click: opens over the list
        XCTAssertTrue(model.showsListReader)
        model.showThread(key("demo-1"))          // j/k while reading: next thread, still open
        XCTAssertTrue(model.showsListReader)
        model.backToList()
        XCTAssertFalse(model.showsListReader)
        XCTAssertEqual(model.selectedThreadKey, key("demo-1"), "the card you came from stays selected")
        // A new message opens over the list and goes back when put away.
        model.startNewMessage()
        XCTAssertTrue(model.showsListReader)
        model.discardComposer()
        XCTAssertFalse(model.showsListReader)
        // Side by side never covers the list.
        model.layout = .sideBySide
        model.openFromList(key("demo-1"))
        XCTAssertFalse(model.showsListReader)
    }

    func testReturningRowGlowsBrieflyThenNothingStaysLit() async {
        let saved = model.layout
        defer { model.layout = saved }
        model.layout = .list
        model.openFromList(key("demo-1"))
        XCTAssertNil(model.listCueKey)
        model.backToList()
        XCTAssertEqual(model.listCueKey, key("demo-1"), "the row you came from glows")
        await wait(700)
        XCTAssertNil(model.listCueKey, "then fades; selection alone doesn't light a row")
        XCTAssertEqual(model.selectedThreadKey, key("demo-1"))
        model.cueListRow(key("demo-1"))          // j/k: stays while moving by keyboard
        await wait(700)
        XCTAssertEqual(model.listCueKey, key("demo-1"))
        model.cueListRow(nil)                    // the pointer takes over
        XCTAssertNil(model.listCueKey)
    }

    func testStarringFollowsTheStarredMailbox() {
        let k = key("demo-1")
        XCTAssertFalse(model.isStarred(k))
        model.toggleStar(k)
        XCTAssertTrue(model.isStarred(k))
        XCTAssertTrue(thread(k)?.labelIds.contains("STARRED") ?? false, "shows in Starred")
        model.toggleStar(k)
        XCTAssertFalse(model.isStarred(k))
        XCTAssertFalse(thread(k)?.labelIds.contains("STARRED") ?? true, "leaves Starred")
    }

    func testReplyWaitsForMessages() {
        model.showThread(key("demo-1"))
        model.closeThread()
        model.startComposer(.reply)
        XCTAssertNil(model.composer, "no thread, no reply")
    }

    func testDraftSurvivesRelaunch() {
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "Rye it is.")]))
        model.collapseComposer()
        XCTAssertTrue(thread(key("demo-1"))!.hasDraft)

        let relaunched = AppModel(container: container)
        relaunched.showThread(key("demo-1"))
        relaunched.startComposer(.reply)
        XCTAssertEqual(relaunched.composer?.body.string, "Rye it is.")
        relaunched.discardComposer()
        XCTAssertFalse(thread(key("demo-1"))!.hasDraft)
    }

    func testBlankReplyLeavesNoDraftButNewMessageSubjectDoes() {
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        model.collapseComposer()
        XCTAssertFalse(thread(key("demo-1"))!.hasDraft)

        model.startNewMessage()
        model.setComposerSubject("Just a subject")
        model.collapseComposer()
        model.startNewMessage()
        XCTAssertEqual(model.composer?.subject, "Just a subject")
        model.discardComposer()
    }

    func testSendThenUndoRestoresComposer() async {
        model.showThread(key("demo-1"))
        let before = model.openThread?.messages.count ?? 0
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "See you at five.")]))
        model.sendComposer()
        XCTAssertEqual(model.openThread?.messages.count, before + 1)
        XCTAssertNotNil(model.pendingSend)
        model.undoSend()
        XCTAssertEqual(model.openThread?.messages.count, before)
        XCTAssertEqual(model.composer?.body.string, "See you at five.")
        model.discardComposer()
    }

    func testSecondSendDeliversTheFirst() async {
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "First")]))
        model.sendComposer()

        model.showThread(key("demo-7"))
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "Second")]))
        model.sendComposer()
        await wait(600)

        XCTAssertNil(model.pendingSend)
        XCTAssertEqual(thread(key("demo-1"))!.messageCount, 4, "the first reply was delivered, not dropped")
        XCTAssertEqual(thread(key("demo-7"))!.messageCount, 3)
    }

    /// Undo send (demo account, a fixture file: nothing is sent): the message waits out its window, and Undo
    /// brings the composer back exactly as it was: recipients, subject, body and attachments.
    func testUndoSendRestoresEverything() throws {
        XCTAssertEqual(AppModel.undoSendSeconds, 10, "a quiet 10-second window")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("undo-fixture.txt")
        try Data("fixture".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        model.startNewMessage()
        model.setComposerRecipients(to: "Lena Fischer <lena@example.com>", cc: "theo@example.com")
        model.setComposerSubject("Specimens")
        model.setComposerBody(RichText(runs: [.init(text: "Italic at 17?")]))
        model.addAttachments([file])
        model.sendComposer()
        XCTAssertTrue(model.hasPendingSend, "held here during the window")
        XCTAssertNil(model.composer)
        model.undoSend()
        let composer = try XCTUnwrap(model.composer)
        XCTAssertEqual(composer.toContacts.map(\.address), ["lena@example.com"])
        XCTAssertEqual(composer.ccContacts.map(\.address), ["theo@example.com"])
        XCTAssertEqual(composer.subject, "Specimens")
        XCTAssertEqual(composer.body.plainText, "Italic at 17?")
        // Kept in the app's outgoing folder while the send waited: same name, same bytes.
        XCTAssertEqual(composer.attachments.map(\.lastPathComponent), [file.lastPathComponent])
        XCTAssertEqual(try composer.attachments.first.map { try Data(contentsOf: $0) }, Data("fixture".utf8))
        XCTAssertFalse(model.hasPendingSend)
        model.discardComposer()
    }

    func testUndoIsGoneOnceDeliveryStarts() async {
        model.showThread(key("demo-1"))
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "Hello")]))
        model.sendComposer()
        await wait(450)
        XCTAssertNil(model.pendingSend)
        model.undoSend()
        XCTAssertNil(model.composer, "undo after delivery does nothing")
    }

    func testNewMessageGoesToSent() async {
        model.startNewMessage()
        model.setComposerRecipients(to: "Lena Fischer <lena@example.com>")
        model.setComposerSubject("Specimens")
        model.setComposerBody(RichText(runs: [.init(text: "Italic at 17?")]))
        model.sendComposer()
        await wait(600)
        let sent = (try? container.mainContext.fetch(FetchDescriptor<MailThread>()))?.filter {
            $0.labelIds.contains("SENT") && $0.subject == "Specimens"
        } ?? []
        XCTAssertEqual(sent.count, 1)
    }

    func testMIMEUsesSenderName() throws {
        model.setDisplayName("Zo\u{00EB} Ellison", for: DemoData.personal)
        let composer = Composer(threadKey: "k", accountEmail: DemoData.personal, mode: .reply, subject: "Re: x",
                                inReplyTo: "<a@b>", references: nil, quotedText: nil,
                                to: [EmailContact(name: "Mara", address: "mara@example.com")], cc: [])
        let message = try model.buildMessage(composer)
        XCTAssertTrue(message.from.hasPrefix("=?UTF-8?B?"))
        XCTAssertTrue(message.from.hasSuffix("<me@example.com>"))
    }

    // MARK: Search

    func testSearchSnapshotFollowsTheStore() {
        let all = (try? container.mainContext.fetch(FetchDescriptor<MailThread>())) ?? []
        let snapshot = SearchSnapshot()
        let hits = snapshot.matches(all, dataVersion: 0, matcher: SearchMatcher("lisbon"), remote: [])
        XCTAssertEqual(hits.map { all[$0].subject }, ["Lisbon in March"])
        thread(key("demo-5"))!.subject = "Porto in May"
        XCTAssertEqual(snapshot.matches(all, dataVersion: 0, matcher: SearchMatcher("lisbon"), remote: []).count, 1,
                       "same version: still the cached snapshot")
        XCTAssertEqual(snapshot.matches(all, dataVersion: 1, matcher: SearchMatcher("lisbon"), remote: []).count, 0)
    }
}

/// Demo replies survive a relaunch, and a card whose count disagrees with its messages is corrected.
@MainActor
final class DemoOutboxTests: XCTestCase {
    func testSentReplyIsStillThereAfterRelaunch() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString).json")
        DemoOutbox.fileURL = file
        AppModel.undoWindow = .milliseconds(200)
        defer { DemoOutbox.fileURL = nil; AppModel.undoWindow = .seconds(5); try? FileManager.default.removeItem(at: file) }

        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let key = MailThread.key(DemoData.personal, "demo-1")
        let model = AppModel(container: container)
        model.showThread(key)
        let firstDate = model.openThread!.messages.first!.date
        model.startComposer(.reply)
        model.setComposerBody(RichText(runs: [.init(text: "hh")]))
        model.sendComposer()
        XCTAssertEqual(model.openThread?.messages.last?.bodyText, "hh", "shows in the open thread right away")
        try await Task.sleep(for: .milliseconds(500))

        let relaunched = AppModel(container: container)
        relaunched.showThread(key)
        let messages = try XCTUnwrap(relaunched.openThread?.messages)
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages.last?.bodyText, "hh")
        XCTAssertTrue(messages.last!.isFromMe)
        XCTAssertEqual(messages.first!.date, firstDate, "the earlier messages keep their times")
        let thread = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first)
        XCTAssertEqual(thread.messageCount, 4)
        XCTAssertTrue(thread.lastFromMe)
    }

    func testCountMismatchIsCorrected() throws {
        DemoOutbox.fileURL = nil
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        let key = MailThread.key(DemoData.personal, "demo-1")
        let thread = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first)
        thread.messageCount = 4
        thread.snippet = "hh"
        model.showThread(key)
        XCTAssertEqual(thread.messageCount, 3)
        XCTAssertNotEqual(thread.snippet, "hh")
    }
}
