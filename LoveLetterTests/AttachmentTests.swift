import SwiftData
import XCTest
@testable import LoveLetter

/// Received attachments and inline pictures (fixtures only).
final class AttachmentTests: XCTestCase {
    private func part(_ mime: String, name: String?, cid: String? = nil, attachmentId: String? = nil, data: String? = nil) -> GmailMessagePart {
        var headers: [GmailHeader] = []
        if let cid { headers.append(GmailHeader(name: "Content-ID", value: "<\(cid)>")) }
        return GmailMessagePart(partId: name ?? cid, mimeType: mime, filename: name ?? "", headers: headers,
                                body: GmailBody(size: 1200, data: data, attachmentId: attachmentId), parts: nil)
    }

    private var fixture: GmailMessage {
        let html = "<p>Our new logo:</p><img src=\"cid:logo123@example\" width=\"120\"><p>Photos attached.</p>"
        let htmlPart = GmailMessagePart(partId: "0", mimeType: "text/html", filename: "", headers: [],
                                        body: GmailBody(size: html.utf8.count, data: Data(html.utf8).base64URLEncodedString(), attachmentId: nil), parts: nil)
        let png = Data([0x89, 0x50, 0x4E, 0x47]).base64URLEncodedString()
        let root = GmailMessagePart(partId: nil, mimeType: "multipart/mixed", filename: "", headers: [], body: nil, parts: [
            htmlPart,
            part("image/png", name: nil, cid: "logo123@example", data: png),
            part("image/jpeg", name: "garden.jpg", attachmentId: "att-photo"),
            part("application/pdf", name: "Plan.pdf", attachmentId: "att-pdf"),
        ])
        return GmailMessage(id: "m1", threadId: "t1", labelIds: ["INBOX"], snippet: nil, internalDate: "1700000000000", payload: root)
    }

    func testPartsAndWhereTheyGo() {
        let message = fixture
        let attachments = message.attachments
        XCTAssertEqual(attachments.count, 3, "a picture placed by Content-ID counts even without a name")
        XCTAssertEqual(attachments.first { $0.contentId != nil }?.contentId, "logo123@example")
        XCTAssertNotNil(attachments.first { $0.contentId != nil }?.inlineData, "small parts carry their bytes")
        let laidOut = AttachmentLayout.split(attachments, html: message.readableHTMLBody)
        XCTAssertEqual(laidOut.images.map(\.filename), ["garden.jpg"], "the logo is already in the HTML; the photo shows in the body")
        XCTAssertEqual(laidOut.files.map(\.filename), ["Plan.pdf"], "other files are chips")
    }

    func testContentIdsPointAtTheAppScheme() {
        let html = "<img src=\"cid:logo123@example\"><div style=\"background:url(cid:bg)\"></div><p>cid: in text stays</p>"
        let out = AttachmentLayout.rewritingContentIds(html)
        XCTAssertTrue(out.contains("src=\"ll-cid:logo123@example\""))
        XCTAssertTrue(out.contains("url(ll-cid:bg)"))
        XCTAssertTrue(out.contains("cid: in text stays"))
        XCTAssertEqual(AttachmentLayout.referencedIds(in: html), ["logo123@example", "bg"])
    }

    func testDownloadsNamesDoNotOverwrite() {
        let folder = URL(fileURLWithPath: "/tmp/fixture")
        var taken: Set<String> = ["Plan.pdf", "Plan 2.pdf"]
        let url = AttachmentLayout.availableName("Plan.pdf", in: folder) { taken.contains($0.lastPathComponent) }
        XCTAssertEqual(url.lastPathComponent, "Plan 3.pdf")
        taken = []
        XCTAssertEqual(AttachmentLayout.availableName("a/b.txt", in: folder) { taken.contains($0.lastPathComponent) }.lastPathComponent, "a-b.txt")
    }

    /// A small part arrives with the message: it's written to the cache once and read from there after.
    @MainActor
    func testInlineBytesAreCached() async throws {
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        defer { model.stopBackgroundWork() }
        let logo = try XCTUnwrap(fixture.attachments.first { $0.contentId != nil })
        let url = try await model.attachmentFile(logo, threadKey: "")
        XCTAssertEqual(try Data(contentsOf: url), Data([0x89, 0x50, 0x4E, 0x47]))
        let again = try await model.attachmentFile(logo, threadKey: "")
        XCTAssertEqual(again, url)
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
