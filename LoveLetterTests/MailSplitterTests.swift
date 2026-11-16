import XCTest
@testable import LoveLetter

/// Real-world-shaped replies (made-up content): only the new part shows; the signature and earlier messages fold.
final class MailSplitterTests: XCTestCase {
    private func text(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    func testGmailReplyWithSignatureAndQuote() {
        let html = """
        <div dir="ltr">Sounds good, see you Thursday.<div><br></div><div><br></div><div><br></div><div>Bring the notes.</div><div><br></div>\
        -- <br><div dir="ltr" class="gmail_signature" data-smartmail="gmail_signature"><div>Jamie Reed</div><div>Studio Example</div></div></div><br>\
        <div class="gmail_quote gmail_quote_container"><div dir="ltr" class="gmail_attr">On Mon, Nov 9, 2026 at 9:14 AM Mara Ellison &lt;mara@example.com&gt; wrote:<br></div>\
        <blockquote class="gmail_quote" style="margin:0px 0px 0px 0.8ex">Thursday at the café?</blockquote></div>
        """
        let split = MailSplitter.split(html)
        XCTAssertEqual(text(split.main), "Sounds good, see you Thursday. Bring the notes.")
        XCTAssertTrue(split.folded?.contains("Jamie Reed") ?? false, "the signature folds")
        XCTAssertTrue(split.folded?.contains("Thursday at the café?") ?? false, "the earlier message folds")
        // Three empty lines become one gap.
        XCTAssertLessThanOrEqual(split.main.components(separatedBy: "<br").count - 1, 1)
    }

    func testAppleMailReply() {
        let html = """
        <div>Yes, that works.</div><div><br><blockquote type="cite"><div>On Nov 9, 2026, at 9:14 AM, Theo Park &lt;theo@example.com&gt; wrote:</div>\
        <div>Can we move to 3?</div></blockquote></div>
        """
        let split = MailSplitter.split(html)
        XCTAssertEqual(text(split.main), "Yes, that works.")
        XCTAssertTrue(split.folded?.contains("Can we move to 3?") ?? false)
    }

    func testOutlookWebReply() {
        let html = """
        <div>Approved.</div><div id="appendonsend"></div><hr style="display:inline-block;width:98%">\
        <div id="divRplyFwdMsg"><b>From:</b> Ana Ruiz<br><b>Sent:</b> Monday, November 9, 2026 9:14 AM<br><b>Subject:</b> Budget</div>\
        <div>Here is the budget for review.</div>
        """
        let split = MailSplitter.split(html)
        XCTAssertEqual(text(split.main), "Approved.")
        XCTAssertTrue(split.folded?.contains("Here is the budget for review.") ?? false)
    }

    func testOutlookDesktopReply() {
        let html = """
        <p>Thanks, received.</p><div><div style="border:none;border-top:solid #E1E1E1 1.0pt"><p><b>From:</b> Lena Fischer \
        &lt;lena@example.com&gt;<br><b>Sent:</b> Monday, November 9, 2026 9:14 AM<br><b>To:</b> Jamie<br><b>Subject:</b> Specimens</p></div></div>\
        <p>Sending the specimens over now.</p>
        """
        let split = MailSplitter.split(html)
        XCTAssertEqual(text(split.main), "Thanks, received.")
        XCTAssertTrue(split.folded?.contains("Sending the specimens") ?? false)
    }

    func testOriginalMessageDivider() {
        let split = MailSplitter.split("<p>See below.</p><p>-----Original Message-----</p><p>Earlier text.</p>")
        XCTAssertEqual(text(split.main), "See below.")
        XCTAssertTrue(split.folded?.contains("Earlier text.") ?? false)
    }

    func testForwardStaysVisible() {
        let html = """
        <div dir="ltr">FYI, see below.<br><br><div class="gmail_quote"><div dir="ltr" class="gmail_attr">---------- Forwarded message ---------<br>\
        From: <b>Studio Billing</b><br>Subject: Invoice</div><br>Your invoice is ready.</div></div>
        """
        let split = MailSplitter.split(html)
        XCTAssertTrue(text(split.main).contains("Your invoice is ready."), "a forward's content is the point")
        XCTAssertNil(split.folded)
    }

    func testPlainMessageIsUnchangedAndLongLinksShorten() {
        let url = "https://example.com/a/very/long/path/that/goes/on/and/on?with=query"
        let split = MailSplitter.split("<div>Here it is: <a href=\"\(url)\">\(url)</a></div>")
        XCTAssertNil(split.folded)
        XCTAssertTrue(split.main.contains("href=\"\(url)\""), "the link itself is kept")
        XCTAssertTrue(split.main.contains("example.com/\u{2026}"), "shown short")
    }

    func testPlainTextSignatureFolds() {
        let parts = QuotedHistory.split("Sounds good.\n\n-- \nJamie Reed\nStudio Example")
        XCTAssertEqual(parts.main.trimmingCharacters(in: .whitespacesAndNewlines), "Sounds good.")
        XCTAssertTrue(parts.quoted?.contains("Jamie Reed") ?? false)
    }
}
