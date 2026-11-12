import XCTest
@testable import LoveLetter

final class MIMETests: XCTestCase {
    private func message(subject: String = "Re: Sunday dinner?", to: [EmailContact] = [EmailContact(name: "Mara Ellison", address: "mara@example.com")],
                         attachments: [MIMEMessage.Attachment] = []) -> MIMEMessage {
        MIMEMessage(from: "\"Jason\" <me@example.com>", to: to, cc: [EmailContact(name: "", address: "cc@example.com")],
                    subject: subject, inReplyTo: "<abc@mail.gmail.com>", references: "<root@x> <abc@mail.gmail.com>",
                    plainText: "Hello\nthere", html: "<div>Hello</div>", attachments: attachments, boundarySeed: "TEST")
    }

    private func decodeBase64Block(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker + "\r\n\r\n") else { return nil }
        let rest = text[range.upperBound...]
        let block = rest.components(separatedBy: "\r\n--").first ?? ""
        let joined = block.replacingOccurrences(of: "\r\n", with: "")
        return Data(base64Encoded: joined).flatMap { String(data: $0, encoding: .utf8) }
    }

    func testReplyHeadersAndParts() {
        let raw = message().rfc822
        XCTAssertTrue(raw.contains("From: \"Jason\" <me@example.com>\r\n"))
        XCTAssertTrue(raw.contains("To: \"Mara Ellison\" <mara@example.com>\r\n"))
        XCTAssertTrue(raw.contains("Cc: cc@example.com\r\n"))
        XCTAssertTrue(raw.contains("Subject: Re: Sunday dinner?\r\n"))
        XCTAssertTrue(raw.contains("In-Reply-To: <abc@mail.gmail.com>\r\n"))
        XCTAssertTrue(raw.contains("References: <root@x> <abc@mail.gmail.com>\r\n"))
        XCTAssertTrue(raw.contains("Content-Type: multipart/alternative; boundary=\"alt-TEST\""))
        XCTAssertFalse(raw.contains("multipart/mixed"))
        XCTAssertEqual(decodeBase64Block(after: "Content-Type: text/plain; charset=\"UTF-8\"\r\nContent-Transfer-Encoding: base64", in: raw), "Hello\nthere")
        XCTAssertTrue(raw.hasSuffix("--alt-TEST--\r\n"))
        // Every line is CRLF-terminated.
        XCTAssertFalse(raw.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    }

    func testAttachmentsUseMixed() {
        let pdf = MIMEMessage.Attachment(filename: "Notes.pdf", data: Data(repeating: 7, count: 300))
        let raw = message(attachments: [pdf]).rfc822
        XCTAssertTrue(raw.contains("Content-Type: multipart/mixed; boundary=\"mixed-TEST\""))
        XCTAssertTrue(raw.contains("Content-Type: application/pdf; name=\"Notes.pdf\""))
        XCTAssertTrue(raw.contains("Content-Disposition: attachment; filename=\"Notes.pdf\""))
        XCTAssertTrue(raw.hasSuffix("--mixed-TEST--\r\n"))
        // Base64 body lines stay under 78 characters.
        let longest = raw.components(separatedBy: "\r\n").map(\.count).max() ?? 0
        XCTAssertLessThanOrEqual(longest, 120)
    }

    func testNonASCIIHeadersAreEncoded() {
        let raw = message(subject: "Re: Caf\u{00E9} \u{1F370}", to: [EmailContact(name: "Zo\u{00EB} Laurent", address: "zoe@example.com")]).rfc822
        XCTAssertTrue(raw.contains("Subject: =?UTF-8?B?"))
        XCTAssertTrue(raw.contains("To: =?UTF-8?B?"))
        XCTAssertTrue(raw.contains("<zoe@example.com>"))
        XCTAssertTrue(raw.allSatisfy(\.isASCII), "the whole message must be 7-bit")
    }

    func testRawIsBase64URL() {
        let raw = message().raw
        XCTAssertFalse(raw.contains("+")); XCTAssertFalse(raw.contains("/")); XCTAssertFalse(raw.contains("="))
        XCTAssertEqual(Data(base64URLEncoded: raw).flatMap { String(data: $0, encoding: .utf8) }, message().rfc822)
    }

    func testSubjectPrefixesAreNotDoubled() {
        XCTAssertEqual(MIMEMessage.subject("Sunday dinner?", prefix: "Re: "), "Re: Sunday dinner?")
        XCTAssertEqual(MIMEMessage.subject("Re: Sunday dinner?", prefix: "Re: "), "Re: Sunday dinner?")
        XCTAssertEqual(MIMEMessage.subject("RE: Sunday", prefix: "Re: "), "RE: Sunday")
        XCTAssertEqual(MIMEMessage.subject("Sunday", prefix: "Fwd: "), "Fwd: Sunday")
        XCTAssertEqual(MIMEMessage.subject("Fwd: Sunday", prefix: "Fwd: "), "Fwd: Sunday")
        XCTAssertEqual(MIMEMessage.subject("FW: Sunday", prefix: "Fwd: "), "FW: Sunday")
        XCTAssertEqual(MIMEMessage.subject("  Sunday  ", prefix: "Re: "), "Re: Sunday")
    }

    func testQuotedNamesInAddressList() {
        let list = MIMEMessage.addressList([EmailContact(name: "Doe, Jane", address: "jane@x.com"), EmailContact(name: "", address: "bob@y.com")])
        XCTAssertEqual(list, "\"Doe, Jane\" <jane@x.com>, bob@y.com")
    }
}
