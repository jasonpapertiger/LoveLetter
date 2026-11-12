import XCTest
@testable import LoveLetter

final class SanitizerTests: XCTestCase {
    private func clean(_ html: String) -> String { HTMLSanitizer.sanitize(html).lowercased() }

    func testScriptsFramesFormsAreRemoved() {
        let html = """
        <p>Hello</p><script>alert(1)</script><SCRIPT src="https://x.com/a.js"></SCRIPT>
        <iframe src="https://evil.example"></iframe><object data="x"></object><embed src="x.swf">
        <form action="https://x.com"><input name="q"><button>Go</button><textarea></textarea><select></select></form>
        <noscript>no</noscript><base href="https://evil/"><link rel="stylesheet" href="https://x.com/a.css">
        <meta http-equiv="refresh" content="0;url=https://evil">
        """
        let out = clean(html)
        for banned in ["<script", "alert(", "<iframe", "<object", "<embed", "<form", "<input", "<button", "<textarea",
                       "<select", "<noscript", "<base", "<link", "http-equiv"] {
            XCTAssertFalse(out.contains(banned), banned)
        }
        XCTAssertTrue(out.contains("<p>hello</p>"))
    }

    func testEventHandlersAndScriptURLs() {
        let html = """
        <img src="a.png" onload="track()" ONERROR='x()' onclick=go()>
        <a href="javascript:alert(1)">x</a><a href=" JaVaScRiPt:alert(1)">y</a><a href='vbscript:msgbox'>z</a>
        <img src="data:text/html;base64,PHNjcmlwdD4=">
        <div style="width: expression(alert(1))">e</div><style>@import url("https://x.com/a.css");</style>
        """
        let out = clean(html)
        XCTAssertFalse(out.contains("onload")); XCTAssertFalse(out.contains("onerror")); XCTAssertFalse(out.contains("onclick"))
        XCTAssertFalse(out.contains("javascript:")); XCTAssertFalse(out.contains("vbscript:"))
        XCTAssertFalse(out.contains("data:text")); XCTAssertFalse(out.contains("expression("))
        XCTAssertFalse(out.contains("@import"))
        XCTAssertTrue(out.contains("<a href"))
    }

    func testRemoteImagesAndRichness() {
        XCTAssertTrue(HTMLSanitizer.hasRemoteImages("<img src=\"https://x.com/p.gif\" width=1 height=1>"))
        XCTAssertTrue(HTMLSanitizer.hasRemoteImages("<div style=\"background:url('http://x.com/b.png')\">"))
        XCTAssertFalse(HTMLSanitizer.hasRemoteImages("<img src=\"cid:logo\">"))
        XCTAssertTrue(HTMLSanitizer.isRich("<table><tr><td>1</td></tr></table>"))
        XCTAssertFalse(HTMLSanitizer.isRich("<div>Just text <b>bold</b></div>"))
    }

    func testPreparedIsCachedAndStable() {
        let html = "<p onclick=\"x\">Hi</p><img src=\"https://x.com/i.png\">"
        let a = HTMLSanitizer.prepared(html), b = HTMLSanitizer.prepared(html)
        XCTAssertEqual(a.html, b.html)
        XCTAssertTrue(a.hasRemoteImages)
        XCTAssertFalse(a.html.contains("onclick"))
    }

    /// The document always hides remote images until allowed, and tracking pixels in reader view.
    func testDocumentHidesRemoteImagesUntilAllowed() {
        let variables = Theme.htmlVariables(palette: .make(darkMode: false, warmth: 8), size: 17)
        let blocked = Theme.htmlDocument("<img src='https://x.com/a.png'>", reader: true, imagesAllowed: false, variables: variables)
        XCTAssertTrue(blocked.contains("img[src^='http']"))
        let allowed = Theme.htmlDocument("<img src='https://x.com/a.png'>", reader: true, imagesAllowed: true, variables: variables)
        XCTAssertFalse(allowed.contains("img[src^='http']"))
        XCTAssertTrue(allowed.contains("img[width=\"1\"]"))
        XCTAssertTrue(Theme.htmlVariablesScript(variables).contains("--ll-fg"))
    }
}
