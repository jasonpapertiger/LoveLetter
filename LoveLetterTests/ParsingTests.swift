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

    // MARK: Reflowing plain text (fixtures written for the tests)

    private let wrapped = """
    Hi Sam, thanks for sending the plans over. I had a look this morning and\r
    they mostly work for us; the one thing we'd change is the meeting place,\r
    which should be the library in Westfield at the usual time on Thursday so\r
    everyone can make it after work.\r
    \r
    Talk soon,\r
    Robin
    """

    func testHardWrappedLinesJoinIntoParagraphs() {
        let paragraphs = PlainTextReflow.paragraphs(wrapped.normalizedPlainText)
        XCTAssertEqual(paragraphs.count, 2)
        XCTAssertTrue(paragraphs[0].hasPrefix("Hi Sam, thanks for sending the plans over. I had a look this morning and they mostly work"))
        XCTAssertTrue(paragraphs[0].contains("library in Westfield at the usual time on Thursday so everyone can make it"))
        XCTAssertFalse(paragraphs[0].contains("\n"), "soft wraps are joined")
        XCTAssertEqual(paragraphs[1], "Talk soon,\nRobin", "a short sign-off keeps its line break")
    }

    func testIntentionalBreaksStay() {
        let text = """
        Here is what we still need from you before the end of the month, please:
        - the signed lease, scanned or photographed clearly enough to read
        - a copy of your photo identification and proof of current address
        1. first item that is long enough to look like it might be wrapped text
        2. second item

        > quoted reply text that runs quite long and would otherwise be joined up
        > with the line after it if we weren't careful about the quote markers

        IMPORTANT NOTICE
        https://example.com/a/very/long/link/that/sits/alone/on/its/own/line/here
        Name        Qty    Price
        Paper       2      $4.00
        --\u{20}
        Robin Example | Studio
        Somewhere Street 12, Westfield
        """
        let paragraphs = PlainTextReflow.paragraphs(text)
        XCTAssertEqual(paragraphs[0].components(separatedBy: "\n").count, 5, "list items stay on their own lines")
        XCTAssertEqual(paragraphs[1].components(separatedBy: "\n").count, 2, "quoted lines stay apart")
        XCTAssertEqual(paragraphs[2].components(separatedBy: "\n").count, 7, "heading, URL, table and signature stay")
    }

    func testShortLinesAreNotJoined() {
        // A poem or an address beside wrapped prose: lines the next word would have fitted on stay.
        let text = wrapped.normalizedPlainText + "\n\nRoses are red\nViolets are blue\nSugar is sweet"
        XCTAssertEqual(PlainTextReflow.paragraphs(text).last?.components(separatedBy: "\n").count, 3)
        XCTAssertNil(PlainTextReflow.wrapWidth(["short", "lines", "only"]), "not wrapped: nothing to join")
    }

    func testFormatFlowed() {
        let flowed = "This paragraph was sent flowed, so its soft \r\nbreaks end with a space and \r\n>From here it continues.\r\n\r\n> Quoted and \r\n> flowed too.\r\n-- \r\nRobin"
        let text = PlainTextReflow.unflow(flowed, delSp: false)
        XCTAssertEqual(text, "This paragraph was sent flowed, so its soft breaks end with a space and \n> From here it continues.\n\n> Quoted and flowed too.\n-- \nRobin".replacingOccurrences(of: "and \n> From", with: "and \n> From"))
        // DelSp=yes: the space marking the break goes too (for languages without spaces between words).
        XCTAssertEqual(PlainTextReflow.unflow("abc \r\ndef", delSp: true), "abcdef")
        XCTAssertEqual(PlainTextReflow.unflow(" stuffed line", delSp: false), "stuffed line", "space-stuffing is removed")
    }

    func testFlowedMessageBodyIsUnflowed() {
        let raw = "One sentence that \r\ncontinues here.\r\n"
        let part = GmailMessagePart(partId: "0", mimeType: "text/plain", filename: nil,
                                    headers: [GmailHeader(name: "Content-Type", value: "text/plain; charset=\"utf-8\"; format=flowed; delsp=no")],
                                    body: GmailBody(size: raw.utf8.count, data: Data(raw.utf8).base64URLEncodedString(), attachmentId: nil), parts: nil)
        let message = GmailMessage(id: "m", threadId: "t", labelIds: nil, snippet: nil, internalDate: nil, payload: part)
        XCTAssertEqual(message.plainTextBody, "One sentence that continues here.")
    }

    func testHTMLLineBreaksReflow() {
        let html = """
        <div>Hi Sam, thanks for sending the plans over. I had a look this morning and<br>
        they mostly work for us; the one thing we&#39;d change is the meeting place,<br>
        which should be the library in Westfield at the usual time on Thursday so<br>
        everyone can make it after work.<br><br>Talk soon,<br>Robin</div>
        """
        let out = HTMLSanitizer.reflowBreaks(html)
        XCTAssertFalse(out.contains("and<br>"), "a soft wrap becomes a space")
        XCTAssertFalse(out.contains("place,<br>"))
        XCTAssertTrue(out.contains("work.<br><br>Talk soon,<br>Robin"), "blank lines and the short sign-off stay")
        XCTAssertEqual(HTMLSanitizer.reflowBreaks("<p>One<br>Two</p>"), "<p>One<br>Two</p>", "short lines aren't touched")
    }
}
