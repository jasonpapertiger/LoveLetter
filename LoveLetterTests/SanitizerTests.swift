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

    func testDesignedVersusMostlyText() {
        // One signal isn't enough: a single table, a background, a logo in a signature.
        XCTAssertFalse(HTMLSanitizer.prepared("<table width=\"600\" cellpadding=\"0\"><tr><td>Hi</td></tr></table>").isDesigned)
        XCTAssertFalse(HTMLSanitizer.prepared("<div style=\"background-color:#123\">Sale</div>").isDesigned)
        XCTAssertFalse(HTMLSanitizer.prepared("<p>Thanks!</p><p><img src=\"cid:logo\"></p>").isDesigned)
        XCTAssertFalse(HTMLSanitizer.prepared("<h1>Letter</h1><p>Some <em>words</em>.</p><ol><li>a</li></ol>").isDesigned)
        // A wide coloured layout is.
        XCTAssertTrue(HTMLSanitizer.prepared("<table width=\"600\" bgcolor=\"#fff\"><tr><td>Sale</td></tr></table>").isDesigned)
        // An email service's markers plus a wide table.
        XCTAssertTrue(HTMLSanitizer.prepared("<table width=\"100%\"><tr><td><img src=\"https://mcusercontent.com/x.png\"></td></tr></table>").isDesigned)
        // Mail from a person needs more evidence; mailing-list mail less.
        let reply = "<div class=\"gmail_quote\"></div><table width=\"600\" bgcolor=\"#fff\"><tr><td>x</td></tr></table>"
        XCTAssertFalse(HTMLSanitizer.prepared(reply).isDesigned)
        XCTAssertTrue(HTMLSanitizer.prepared("<table width=\"600\"><tr><td>x</td></tr></table>").isDesigned(bulk: true))
        // The demo mail: the newsletter, receipt and promo are designed; the essay letter reads as text.
        for (id, designed) in [("demo-13", true), ("demo-14", true), ("demo-16", true), ("demo-17", false)] {
            let html = DemoData.messages(threadId: id, lastDate: Date()).first?.bodyHTML ?? ""
            XCTAssertFalse(html.isEmpty, id)
            XCTAssertEqual(HTMLSanitizer.prepared(html).isDesigned, designed, id)
            XCTAssertFalse(html.contains("src=\"http"), "\(id) loads nothing remote")
        }
    }

    func testContentRulesCompile() async {
        let blockAll = await HTMLRules.shared.lists(imagesAllowed: false)
        let images = await HTMLRules.shared.lists(imagesAllowed: true)
        XCTAssertEqual(blockAll.count, 1)
        XCTAssertEqual(images.count, 1)
    }

    func testListUnsubscribeParsing() {
        let oneClick = ListUnsubscribe.parse(header: "<mailto:u@x.com?subject=stop>, <https://x.com/u?id=1>",
                                             post: "List-Unsubscribe=One-Click")
        XCTAssertEqual(oneClick?.method, .oneClick(URL(string: "https://x.com/u?id=1")!))
        // No List-Unsubscribe-Post: the mailto wins over a web page.
        XCTAssertEqual(ListUnsubscribe.parse(header: "<https://x.com/u>, <mailto:u@x.com?subject=stop>", post: nil)?.method,
                       .mail(address: "u@x.com", subject: "stop", body: "unsubscribe"))
        // One-click needs https.
        XCTAssertEqual(ListUnsubscribe.parse(header: "<http://x.com/u>", post: "List-Unsubscribe=One-Click")?.method,
                       .page(URL(string: "http://x.com/u")!))
        XCTAssertNil(ListUnsubscribe.parse(header: "<javascript:alert(1)>", post: nil))
        XCTAssertNil(ListUnsubscribe.parse(header: nil, post: nil))
        let request = ListUnsubscribe.oneClickRequest(URL(string: "https://x.com/u")!)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(String(data: request.httpBody ?? Data(), encoding: .utf8), "List-Unsubscribe=One-Click")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNotNil(DemoData.messages(threadId: "demo-13", lastDate: Date()).first?.unsubscribe)
    }

    /// The fast design score (literal anchors, short windows) scores exactly as the whole-body regexes did.
    func testDesignScoreMatchesReference() {
        func reference(_ html: String) -> Int {
            func has(_ pattern: String) -> Bool { html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
            func count(_ pattern: String) -> Int {
                (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?
                    .numberOfMatches(in: html, range: NSRange(html.startIndex..., in: html)) ?? 0
            }
            var score = 0
            if has("mailchimp|mcusercontent|list-manage\\.com|klaviyo|substack|sendgrid|hubspot|hs-email|campaign-archive|mailjet|constantcontact|convertkit") { score += 2 }
            if has("<table\\b[^>]*(width\\s*=\\s*[\"']?(100%|[4-9][0-9]{2})|max-width\\s*:\\s*[4-9][0-9]{2}px|width\\s*:\\s*[4-9][0-9]{2}px)")
                || has("max-width\\s*:\\s*[5-7][0-9]{2}px") { score += 1 }
            if has("\\bbgcolor\\s*=") || count("background(-color)?\\s*:\\s*#") >= 3 { score += 1 }
            if count("<table\\b") >= 3 { score += 1 }
            return score
        }
        var samples = [
            "<p>Hi there</p>",
            "<TABLE WIDTH=\"600\"><tr><td>x</td></tr></TABLE>",
            "<table class=a><table><table>",
            "<tables><tablex>",
            "<div style=\"MAX-WIDTH : 640px\">x</div>",
            "<td BGCOLOR = '#fff'>", "<td xbgcolor='#fff'>",
            "<p style='background: #fff'></p><p style='background-color:#000'></p><span style='background :#abc'>",
            "<img src='https://mcusercontent.com/a.png'>", "Sent via HubSpot", "<table style='width: 450px'>",
            "<table width=\"100%\">", "<table width=\"300\">", "max-width:480px", "",
        ]
        for n in 1...40 {
            samples += DemoData.messages(threadId: "demo-\(n)", lastDate: Date()).compactMap(\.bodyHTML)
        }
        for html in samples {
            XCTAssertEqual(HTMLSanitizer.designScore(html), reference(html), "differs for a sample of \(html.count) characters")
        }
    }
}
