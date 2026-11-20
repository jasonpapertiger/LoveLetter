import AppKit
import SwiftData
import XCTest
@testable import LoveLetter

/// Pictures in a message being written (fixture images; nothing is sent).
@MainActor
final class InlineImageTests: XCTestCase {
    private func fixtureImage(width: Int, height: Int, transparent: Bool) throws -> URL {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        (transparent ? NSColor.clear : NSColor.systemTeal).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSColor.systemOrange.setFill()
        NSRect(x: 10, y: 10, width: width / 2, height: height / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(width)x\(height)-\(transparent).png")
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    func testLargePhotosAreScaledDownAndPicturesKeepTransparency() throws {
        let photo = try XCTUnwrap(InlineImageStore.store(fileAt: try fixtureImage(width: 3000, height: 2000, transparent: false)))
        XCTAssertEqual(photo.pathExtension, "jpeg")
        let size = try XCTUnwrap(NSImageRep(contentsOf: photo))
        XCTAssertEqual(max(size.pixelsWide, size.pixelsHigh), InlineImageStore.maxPixels)
        let cutout = try XCTUnwrap(InlineImageStore.store(fileAt: try fixtureImage(width: 200, height: 100, transparent: true)))
        XCTAssertEqual(cutout.pathExtension, "png", "transparency stays PNG")
        XCTAssertNil(InlineImageStore.store(data: Data("not a picture".utf8)))
    }

    func testBodyWithAPicture() throws {
        let path = "/tmp/Outgoing/Inline/abc-123.jpeg"
        let body = RichText(runs: [.init(text: "Here it is:\n"), .init(text: RichText.imageCharacter, image: path), .init(text: "\nNice?")])
        XCTAssertFalse(RichText(runs: [.init(text: RichText.imageCharacter, image: path)]).isBlank, "a picture alone is something written")
        XCTAssertEqual(body.inlineImages, [path])
        XCTAssertTrue(body.html.contains("<img src=\"cid:\(RichText.contentId(path))\""))
        XCTAssertFalse(body.plainText.contains(RichText.imageCharacter), "no stray character in the plain text")
        // Drafts keep it (the body is saved as-is).
        let restored = try JSONDecoder().decode(RichText.self, from: JSONEncoder().encode(body))
        XCTAssertEqual(restored, body)
        // Old drafts (no image key) still read.
        let old = try JSONDecoder().decode(RichText.self, from: Data(#"{"runs":[{"text":"Hi","bold":false,"italic":false,"quiet":false}]}"#.utf8))
        XCTAssertEqual(old.string, "Hi")
    }

    func testEditorRoundTripsAPicture() throws {
        let file = try XCTUnwrap(InlineImageStore.store(fileAt: try fixtureImage(width: 900, height: 600, transparent: false)))
        let body = RichText(runs: [.init(text: "Look\n"), .init(text: RichText.imageCharacter, image: file.path), .init(text: "\nThanks")])
        let palette = Palette.make(darkMode: false, warmth: 8)
        let shown = Theme.composerText(body, size: 17, palette: palette)
        let attachment = shown.attribute(.attachment, at: 5, effectiveRange: nil) as? NSTextAttachment
        XCTAssertEqual(attachment?.bounds.width, Theme.readingColumnWidth, "a wide picture shows at the reading width")
        // A size change restyles the text and keeps the picture.
        let restyled = NSMutableAttributedString(attributedString: shown)
        Theme.restyleParagraphs(restyled, size: 20, palette: palette)
        XCTAssertEqual(Theme.richText(from: restyled).inlineImages, [file.path])
        XCTAssertEqual(Theme.richText(from: shown).plainText, "Look\n\nThanks")
    }

    func testMessageCarriesPicturesAsRelatedParts() {
        var mail = MIMEMessage(from: "me@example.com", to: [EmailContact(name: "Ana", address: "ana@example.com")], subject: "Pics",
                               plainText: "Here", html: "<img src=\"cid:ll-a@loveletter\">")
        mail.inlineImages = [MIMEMessage.InlineImage(contentId: "ll-a@loveletter", filename: "a.jpeg", data: Data([1, 2, 3]))]
        mail.boundarySeed = "X"
        var raw = mail.rfc822
        XCTAssertTrue(raw.contains("Content-Type: multipart/related; type=\"multipart/alternative\"; boundary=\"rel-X\""))
        XCTAssertTrue(raw.contains("--rel-X\r\nContent-Type: multipart/alternative; boundary=\"alt-X\""), "the body's alternative comes first")
        XCTAssertTrue(raw.contains("Content-ID: <ll-a@loveletter>"))
        XCTAssertTrue(raw.contains("Content-Disposition: inline; filename=\"a.jpeg\""))
        XCTAssertTrue(raw.contains("Content-Type: image/jpeg"))
        // With a file attached as well: mixed outside, related inside it.
        mail.attachments = [MIMEMessage.Attachment(filename: "Plan.pdf", data: Data([4]))]
        raw = mail.rfc822
        XCTAssertTrue(raw.contains("Content-Type: multipart/mixed; boundary=\"mixed-X\""))
        XCTAssertTrue(raw.contains("--mixed-X\r\nContent-Type: multipart/related"))
        XCTAssertTrue(raw.contains("Content-Disposition: attachment; filename=\"Plan.pdf\""))
    }

    /// Pasting (or dropping) a picture file puts the picture in, never its path; another kind of file attaches.
    func testPastingFilesIntoTheEditor() throws {
        let view = ComposerTextView.makeComposer()
        var attached: [URL] = []
        view.onAttachFiles = { attached += $0 }
        let picture = try fixtureImage(width: 300, height: 200, transparent: false)
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("Plan fixture.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdf)
        let pboard = NSPasteboard(name: NSPasteboard.Name("LoveLetterTests.paste"))
        pboard.clearContents()
        pboard.writeObjects([picture as NSURL, pdf as NSURL])
        XCTAssertTrue(view.readSelection(from: pboard))
        let text = try XCTUnwrap(view.textStorage)
        XCTAssertFalse(text.string.contains("/"), "no path as text")
        XCTAssertEqual(Theme.richText(from: text).inlineImages.count, 1)
        XCTAssertEqual(attached, [pdf])
    }

    /// A composer with a picture builds a message whose HTML points at the picture's part.
    func testComposerMessageIncludesThePicture() throws {
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        defer { model.stopBackgroundWork() }
        let file = try XCTUnwrap(InlineImageStore.store(fileAt: try fixtureImage(width: 400, height: 300, transparent: false)))
        model.startNewMessage()
        model.setComposerRecipients(to: "Ana <ana@example.com>")
        model.setComposerSubject("Picture")
        model.setComposerBody(RichText(runs: [.init(text: "Here\n"), .init(text: RichText.imageCharacter, image: file.path)]))
        let mail = try model.buildMessage(try XCTUnwrap(model.composer))
        XCTAssertEqual(mail.inlineImages.count, 1)
        XCTAssertTrue(mail.html.contains("cid:\(mail.inlineImages[0].contentId)"))
        XCTAssertTrue(mail.rfc822.contains("multipart/related"))
        model.discardComposer()
    }
}
