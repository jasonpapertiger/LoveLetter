import SwiftData
import XCTest
@testable import LoveLetter

/// Recipient suggestions, with made-up people only.
final class PeopleTests: XCTestCase {
    private let me = "me@example.com"

    private func message(_ id: String, from: String, to: String, cc: String? = nil, daysAgo: Double, sent: Bool = false) -> GmailMessage {
        var headers = [GmailHeader(name: "From", value: from), GmailHeader(name: "To", value: to)]
        if let cc { headers.append(GmailHeader(name: "Cc", value: cc)) }
        let ms = (Date().timeIntervalSince1970 - daysAgo * 86_400) * 1000
        return GmailMessage(id: id, threadId: "t", labelIds: sent ? ["SENT"] : ["INBOX"], snippet: nil,
                            internalDate: String(Int(ms)),
                            payload: GmailMessagePart(partId: nil, mimeType: "text/plain", filename: nil, headers: headers,
                                                      body: nil, parts: nil))
    }

    func testRecordingCountsPeopleOnceAndSkipsMeAndAutomated() async {
        let book = PeopleBook(directory: nil)
        let messages = [
            message("1", from: "Ana Ruiz <ana@example.com>", to: me, daysAgo: 2),
            message("2", from: "Me <\(me)>", to: "ana@example.com", cc: "Theo Park <theo@example.com>", daysAgo: 1, sent: true),
            message("3", from: "Shop <no-reply@shop.example>", to: me, daysAgo: 1),
            message("4", from: "Alerts <notifications@service.example>", to: me, daysAgo: 1),
        ]
        await book.record(messages, account: me, me: [me])
        await book.record(messages, account: me, me: [me])   // syncing the same thread again
        let people = await book.snapshot()[me] ?? []
        XCTAssertEqual(Set(people.map(\.email)), ["ana@example.com", "theo@example.com"])
        let ana = people.first { $0.email == "ana@example.com" }
        XCTAssertEqual(ana?.sent, 1)
        XCTAssertEqual(ana?.received, 1, "counted once, though synced twice")
        XCTAssertEqual(ana?.name, "Ana Ruiz", "the name from the header is kept")
    }

    func testRankingPrefersFromAccountThenPrefixThenFrecency() {
        let now = Date()
        let often = Person(email: "mara@example.com", name: "Mara Ellison", sent: 10, received: 5, lastSent: now, lastReceived: now)
        let rarely = Person(email: "marco@example.com", name: "Marco Vale", sent: 0, received: 1, lastReceived: now.addingTimeInterval(-90 * 86_400))
        let laterWord = Person(email: "ann@example.com", name: "Ann Marlow", sent: 20, received: 20, lastSent: now, lastReceived: now)
        let other = Person(email: "mari@other.example", name: "Mari Other", sent: 50, received: 50, lastSent: now, lastReceived: now)
        let people = ["work@example.com": [often, rarely, laterWord], "home@example.com": [other]]

        let found = PeopleRanking.suggestions("mar", people: people, fromAccount: "work@example.com", exclude: [])
        XCTAssertEqual(found.map(\.email), ["mara@example.com", "marco@example.com", "ann@example.com", "mari@other.example"],
                       "the From account's people first; a name starting with it before a later word; then frecency")
        // Two words: both must match.
        XCTAssertEqual(PeopleRanking.suggestions("mara ell", people: people, fromAccount: "work@example.com", exclude: []).map(\.email),
                       ["mara@example.com"])
        // Already on the message: not suggested.
        XCTAssertFalse(PeopleRanking.suggestions("mar", people: people, fromAccount: "work@example.com",
                                                 exclude: ["mara@example.com"]).contains { $0.email == "mara@example.com" })
        // Matching the address too.
        XCTAssertEqual(PeopleRanking.suggestions("other", people: people, fromAccount: "work@example.com", exclude: []).map(\.email),
                       ["mari@other.example"])
        XCTAssertTrue(PeopleRanking.suggestions(" ", people: people, fromAccount: "work@example.com", exclude: []).isEmpty)
    }

    func testSentCountsMoreThanReceived() {
        let now = Date()
        let wroteTo = Person(email: "a@example.com", name: "A", sent: 2, received: 0, lastSent: now)
        let heardFrom = Person(email: "b@example.com", name: "B", sent: 0, received: 6, lastReceived: now)
        XCTAssertGreaterThan(wroteTo.score(now: now), heardFrom.score(now: now))
    }

    func testAutomatedAddresses() {
        for address in ["noreply@x.com", "no-reply@x.com", "donotreply@x.com", "notifications@x.com", "mailer-daemon@x.com",
                        "noreply-billing@x.com"] {
            XCTAssertTrue(PeopleRanking.isAutomated(address), address)
        }
        for address in ["nora@x.com", "ana@x.com", "replies@x.com"] {
            XCTAssertFalse(PeopleRanking.isAutomated(address), address)
        }
    }

    func testContactsAreSuggestedAndRemovable() async {
        let book = PeopleBook(directory: nil)
        await book.addContacts([EmailContact(name: "Lena Fischer", address: "lena@example.com"),
                                EmailContact(name: "Me", address: me)], account: me, me: [me])
        var people = await book.snapshot()[me] ?? []
        XCTAssertEqual(people.map(\.email), ["lena@example.com"], "my own address isn't a suggestion")
        XCTAssertTrue(people[0].isContact)
        await book.removeContacts(["lena@example.com"], account: me)
        people = await book.snapshot()[me] ?? []
        XCTAssertTrue(people.isEmpty, "a removed contact with no mail goes")
    }

    // MARK: To / Cc text

    func testRecipientTextSplitsChipsAndTyping() {
        let parts = RecipientText.split("\"Ruiz, Ana\" <ana@example.com>, theo@example.com, Mar")
        XCTAssertEqual(parts.contacts.map(\.address), ["ana@example.com", "theo@example.com"])
        XCTAssertEqual(parts.contacts.first?.name, "Ruiz, Ana")
        XCTAssertEqual(parts.pending, "Mar")
        XCTAssertEqual(RecipientText.split("theo@example.com").pending, "")
        XCTAssertEqual(RecipientText.join(parts.contacts, pending: "Mar"),
                       "\"Ruiz, Ana\" <ana@example.com>, theo@example.com, Mar")
        XCTAssertNil(RecipientText.contact("ana@"))
        XCTAssertNil(RecipientText.contact("ana@example"))
        XCTAssertEqual(RecipientText.contact("Ana <ana@example.com>")?.address, "ana@example.com")
    }

    // MARK: Google contacts

    func testGoogleContactsPageDecodes() throws {
        let json = """
        {"connections":[{"resourceName":"people/1","names":[{"displayName":"Rowan Hale"}],
          "emailAddresses":[{"value":"Rowan@Example.com"},{"value":"rowan.home@example.com"}]},
          {"resourceName":"people/2","metadata":{"deleted":true},"emailAddresses":[{"value":"old@example.com"}]},
          {"resourceName":"people/3","names":[{"displayName":"No Email"}]}],
         "nextSyncToken":"abc"}
        """
        let page = try JSONDecoder().decode(GoogleContacts.Page.self, from: Data(json.utf8))
        let entries = page.connections ?? []
        XCTAssertEqual(entries[0].contacts.map(\.address), ["rowan@example.com", "rowan.home@example.com"])
        XCTAssertEqual(entries[0].contacts.first?.name, "Rowan Hale")
        XCTAssertTrue(entries[1].isDeleted)
        XCTAssertTrue(entries[2].contacts.isEmpty)
        XCTAssertEqual(page.nextSyncToken, "abc")
    }

    /// In the app: demo mail suggests the demo's people, the From account's first, without the ones already added.
    @MainActor
    func testModelSuggestsForDemoAccount() throws {
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        defer { model.stopBackgroundWork() }
        let account = DemoData.accountEmails.first ?? ""
        let found = model.recipientSuggestions("ma", fromAccount: account, excluding: [])
        XCTAssertEqual(found.first?.name, "Mara Ellison")
        let without = model.recipientSuggestions("ma", fromAccount: account,
                                                 excluding: [EmailContact(name: "Mara Ellison", address: found.first?.email ?? "")])
        XCTAssertFalse(without.contains { $0.name == "Mara Ellison" })
    }
}
