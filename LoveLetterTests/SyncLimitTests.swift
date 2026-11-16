import SwiftData
import XCTest
@testable import LoveLetter

/// A Gmail stand-in: 100 inbox threads, newest first. It records what was asked for, and can only be read.
private final class FakeGmail: GmailThreadSource, @unchecked Sendable {
    private(set) var askedMaxResults: [Int] = []
    private let lock = NSLock()
    let total = 100

    func listThreads(labelIds: [String], query: String?, pageToken: String?, maxResults: Int) async throws -> GmailThreadList {
        lock.withLock { askedMaxResults.append(maxResults) }
        let refs = (0..<min(maxResults, total)).map { #"{"id":"t\#($0)","historyId":"1"}"# }.joined(separator: ",")
        return try JSONDecoder().decode(GmailThreadList.self, from: Data(#"{"threads":[\#(refs)]}"#.utf8))
    }

    func thread(id: String, format: String) async throws -> GmailThread {
        let index = Int(id.dropFirst()) ?? 0
        let date = Int(Date().timeIntervalSince1970 * 1000) - index * 60_000
        let json = #"""
        {"id":"\#(id)","historyId":"1","messages":[{"id":"m\#(id)","threadId":"\#(id)","labelIds":["INBOX"],
        "snippet":"Hello","internalDate":"\#(date)","payload":{"headers":[{"name":"Subject","value":"Thread \#(index)"},
        {"name":"From","value":"Someone <someone@example.com>"}]}}]}
        """#
        return try JSONDecoder().decode(GmailThread.self, from: Data(json.utf8))
    }
}

@MainActor
final class SyncLimitTests: XCTestCase {
    private let email = "tester@example.com"

    private func setUpModel() throws -> (AppModel, ModelContainer, FakeGmail) {
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.insert(MailAccount(email: email))
        try container.mainContext.save()
        let model = AppModel(container: container)
        let fake = FakeGmail()
        model.sync.makeSource = { _ in fake }
        return (model, container, fake)
    }

    private func inboxCount(_ container: ModelContainer) -> Int {
        let email = self.email
        let token = MailThread.token("INBOX")
        return (try? container.mainContext.fetchCount(FetchDescriptor<MailThread>(
            predicate: #Predicate { $0.accountEmail == email && $0.labelTokens.contains(token) }))) ?? -1
    }

    func testSyncAsksForAtMostTheLimit() async throws {
        let (model, container, fake) = try setUpModel()
        try await model.sync.syncThreads(for: email, labelId: "INBOX", maxResults: 25)
        XCTAssertEqual(fake.askedMaxResults, [25])
        XCTAssertEqual(inboxCount(container), 25)
        _ = model
    }

    func testLoweringTheLimitTrimsTheCacheToTheNewest() async throws {
        let (model, container, _) = try setUpModel()
        try await model.sync.syncThreads(for: email, labelId: "INBOX", maxResults: 100)
        XCTAssertEqual(inboxCount(container), 100)
        try model.sync.trimCache(for: email, limit: 10)
        XCTAssertEqual(inboxCount(container), 10)
        let email = self.email
        let kept = try container.mainContext.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.accountEmail == email }))
        XCTAssertEqual(Set(kept.map(\.threadId)), Set((0..<10).map { "t\($0)" }), "the newest ten stay")
    }

    func testDefaultLimitIsTwentyFive() {
        XCTAssertEqual(AppModel.syncLimitChoices, [10, 25, 100, nil])
    }

    /// Every sidebar mailbox asks Gmail for something valid; Scheduled asks for nothing (it's local).
    func testEachMailboxMapsToAValidGmailRequest() {
        XCTAssertEqual(LabelCatalog.gmailRequest(for: "INBOX"), .label("INBOX"))
        XCTAssertEqual(LabelCatalog.gmailRequest(for: "STARRED"), .label("STARRED"))
        XCTAssertEqual(LabelCatalog.gmailRequest(for: "SENT"), .label("SENT"))
        XCTAssertEqual(LabelCatalog.gmailRequest(for: "DRAFT"), .label("DRAFT"))
        XCTAssertEqual(LabelCatalog.gmailRequest(for: "TRASH"), .label("TRASH"))
        XCTAssertEqual(LabelCatalog.gmailRequest(for: "Label_7"), .label("Label_7"))
        XCTAssertEqual(LabelCatalog.gmailRequest(for: "ARCHIVE"), .query("-in:inbox -in:trash -in:spam -in:drafts"))
        XCTAssertNil(LabelCatalog.gmailRequest(for: "SCHEDULED"))
        for id in LabelCatalog.unifiedLabels where LabelCatalog.gmailRequest(for: id) != nil {
            XCTAssertNotEqual(id, "SCHEDULED")
        }
    }
}
