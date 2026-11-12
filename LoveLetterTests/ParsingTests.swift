import XCTest
@testable import LoveLetter

final class ParsingTests: XCTestCase {
    // MARK: Addresses

    func testCommasInsideQuotesDontSplit() {
        let list = EmailContact.list("\"Doe, Jane\" <jane@x.com>, bob@y.com; \"Lee; Ann\" <ann@z.com>")
        XCTAssertEqual(list, [EmailContact(name: "Doe, Jane", address: "jane@x.com"),
                              EmailContact(name: "", address: "bob@y.com"),
                              EmailContact(name: "Lee; Ann", address: "ann@z.com")])
    }

    func testAddressEdgeCases() {
        XCTAssertEqual(EmailContact.list("Mara Ellison <MARA@Example.com>").first, EmailContact(name: "Mara Ellison", address: "mara@example.com"))
        XCTAssertEqual(EmailContact.list("  "), [])
        XCTAssertEqual(EmailContact.list("not an address"), [])
        XCTAssertEqual(EmailContact.list("\"bob@corp.com, via List\" <list@x.com>"), [EmailContact(name: "bob@corp.com, via List", address: "list@x.com")])
        XCTAssertEqual(EmailAddress.displayName("jane@x.com"), "jane@x.com")
        XCTAssertEqual(EmailContact(name: "Doe, Jane", address: "j@x.com").headerValue, "\"Doe, Jane\" <j@x.com>")
    }

    // MARK: Quoted history

    func testQuoteDetection() {
        let cases: [(String, String, Bool)] = [
            ("Sounds good.\n\nOn Tue, Nov 10, 2026 at 7:14 PM Mara <m@x.com> wrote:\n> Hi", "Sounds good.", true),
            ("Thanks!\n\nOn Tue, Nov 10, 2026 at 7:14 PM Mara <m@x.com>\nwrote:\n\n> Hi", "Thanks!", true),
            ("Agreed.\n\n> one\n> two", "Agreed.", true),
            ("Noted.\n\n-----Original Message-----\nFrom: Theo\nSent: Monday", "Noted.", true),
            ("Noted.\n\nFrom: Theo\nSent: Monday\nTo: me", "Noted.", true),
            ("No quotes here.\n\nTwo paragraphs.", "No quotes here.\n\nTwo paragraphs.", false),
            ("> only a quote\n> nothing else", "> only a quote\n> nothing else", false),
            ("On the other hand, I wrote this myself.", "On the other hand, I wrote this myself.", false),
        ]
        for (body, main, folded) in cases {
            let split = QuotedHistory.split(body)
            XCTAssertEqual(split.main, main, body)
            XCTAssertEqual(split.quoted != nil, folded, body)
        }
    }

    func testParagraphsDropQuotes() {
        let message = ThreadMessage(id: "1", from: "Mara", to: "me", date: Date(),
                                    bodyText: "First.\r\n\r\nSecond.\n\nOn Mon, Mara <m@x.com> wrote:\n> old")
        XCTAssertEqual(message.paragraphs, ["First.", "Second."])
        XCTAssertNotNil(message.quotedHistory)
    }

    // MARK: Search

    func testSearchMatcher() {
        func hit(_ q: String, subject: String = "Lisbon in March", participants: String = "Sam Okafor",
                 snippet: String = "A flat near Alfama", unread: Bool = false, starred: Bool = false) -> Bool {
            SearchMatcher(q).matches(subject: subject, participants: participants, snippet: snippet, isUnread: unread, isStarred: starred)
        }
        XCTAssertTrue(hit("lisbon"))
        XCTAssertTrue(hit("LISBON march"))
        XCTAssertFalse(hit("lisbon april"))
        XCTAssertTrue(hit("alfama"))
        XCTAssertTrue(hit("from:sam"))
        XCTAssertFalse(hit("from:lisbon"))
        XCTAssertTrue(hit("subject:march"))
        XCTAssertFalse(hit("subject:alfama"))
        XCTAssertTrue(hit("is:unread", unread: true))
        XCTAssertFalse(hit("is:unread", unread: false))
        XCTAssertTrue(hit("is:read", unread: false))
        XCTAssertTrue(hit("is:starred lisbon", starred: true))
        XCTAssertFalse(hit("is:starred", starred: false))
        XCTAssertTrue(hit("has:attachment lisbon"), "unknown operators are left to Gmail")
        XCTAssertTrue(hit("elements", subject: "The \u{00C9}l\u{00E9}ments"), "accents are ignored")
        XCTAssertTrue(hit("", subject: "anything"))
    }

    // MARK: Labels

    func testLabelTokens() {
        let thread = MailThread(accountEmail: "me@x.com", threadId: "t1")
        thread.setLabels(["INBOX", "UNREAD", "STARRED", "Label_1"])
        XCTAssertEqual(thread.labelTokens, ",INBOX,UNREAD,STARRED,Label_1,")
        XCTAssertTrue(thread.isUnread); XCTAssertTrue(thread.isStarred)
        XCTAssertEqual(thread.labelIds, ["INBOX", "UNREAD", "STARRED", "Label_1"])
        XCTAssertTrue(thread.labelTokens.contains(MailThread.token("INBOX")))
        XCTAssertFalse(thread.labelTokens.contains(MailThread.token("INBO")), "tokens match whole labels only")
        thread.setLabels(["Label_1"])
        XCTAssertFalse(thread.isUnread); XCTAssertFalse(thread.isStarred)
        thread.setLabels([])
        XCTAssertEqual(thread.labelIds, [])
    }

    // MARK: Formatting

    func testDates() {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 15))!
        let thisYear = calendar.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 9))!
        let lastYear = calendar.date(from: DateComponents(year: 2024, month: 3, day: 4, hour: 9))!
        XCTAssertFalse(MailDateText.short(thisYear, now: now).contains("2024"))
        XCTAssertNotEqual(MailDateText.short(thisYear, now: now), MailDateText.short(lastYear, now: now))
        XCTAssertTrue(MailDateText.reading(Date()).hasPrefix("Today"))
        XCTAssertFalse(MailDateText.fileSize(22_505).isEmpty)
    }

    // MARK: Rich text

    func testRichTextExports() {
        let rich = RichText(runs: [.init(text: "Hi "), .init(text: "there", bold: true), .init(text: " & "),
                                   .init(text: "you", italic: true, link: "https://x.com"),
                                   .init(text: "\n\u{2022} one\n\u{2022} two\nend")])
        XCTAssertEqual(rich.plainText, "Hi there & you (https://x.com)\n- one\n- two\nend")
        XCTAssertEqual(rich.html, "<div dir=\"ltr\"><div>Hi <b>there</b> &amp; <a href=\"https://x.com\"><i>you</i></a></div><ul><li>one</li><li>two</li></ul><div>end</div></div>")
        XCTAssertEqual(rich.readingText, "Hi there & you (https://x.com)\n\n- one\n\n- two\n\nend")
        XCTAssertTrue(RichText(runs: [.init(text: " \n ")]).isBlank)
        XCTAssertEqual(RichText.escape("<a href=\"x\">&"), "&lt;a href=&quot;x&quot;&gt;&amp;")
    }

    // MARK: Base64URL and charsets

    func testBase64URLRoundTrip() {
        for length in 0..<12 {
            let data = Data((0..<length).map { UInt8(($0 * 37 + 250) % 256) })
            XCTAssertEqual(Data(base64URLEncoded: data.base64URLEncodedString()), data)
        }
    }

    func testCharsetDecoding() {
        let latin = "Caf\u{00E9} \u{20AC}".data(using: .windowsCP1252)!
        XCTAssertEqual(GmailMessagePart.decode(latin, charset: "windows-1252"), "Caf\u{00E9} \u{20AC}")
        XCTAssertEqual(GmailMessagePart.decode(latin, charset: nil), "Caf\u{00E9} \u{20AC}", "falls back past invalid UTF-8")
        let sjis = "\u{65E5}\u{672C}".data(using: .shiftJIS)!
        XCTAssertEqual(GmailMessagePart.decode(sjis, charset: "Shift_JIS"), "\u{65E5}\u{672C}")
    }
}
