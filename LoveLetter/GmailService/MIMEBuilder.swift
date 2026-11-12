import Foundation
import UniformTypeIdentifiers

/// Builds an RFC 5322 / MIME message for Gmail's messages.send.
/// multipart/alternative (text/plain + text/html), wrapped in multipart/mixed when there are attachments.
struct MIMEMessage {
    struct Attachment {
        let filename: String
        let data: Data
        var mimeType: String {
            UTType(filenameExtension: (filename as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        }
    }

    var from: String
    var to: [EmailContact]
    var cc: [EmailContact] = []
    var subject: String
    var inReplyTo: String? = nil
    var references: String? = nil
    var plainText: String
    var html: String
    var attachments: [Attachment] = []
    var boundarySeed = UUID().uuidString.replacingOccurrences(of: "-", with: "")

    /// "Re: "/"Fwd: " prefixed once.
    static func subject(_ original: String, prefix: String) -> String {
        let trimmed = original.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        let known = prefix == "Re: " ? ["re:"] : ["fwd:", "fw:"]
        if known.contains(where: { lower.hasPrefix($0) }) { return trimmed }
        return prefix + trimmed
    }

    var rfc822: String {
        var headers: [String] = []
        headers.append("From: \(from)")
        headers.append("To: \(Self.addressList(to))")
        if !cc.isEmpty { headers.append("Cc: \(Self.addressList(cc))") }
        headers.append("Subject: \(Self.encodedWord(subject))")
        if let inReplyTo { headers.append("In-Reply-To: \(inReplyTo)") }
        if let references, !references.isEmpty { headers.append("References: \(references)") }
        headers.append("MIME-Version: 1.0")

        let alternativeBoundary = "alt-\(boundarySeed)"
        let alternative = [
            "--\(alternativeBoundary)",
            "Content-Type: text/plain; charset=\"UTF-8\"",
            "Content-Transfer-Encoding: base64",
            "",
            Self.base64Lines(Data(plainText.utf8)),
            "--\(alternativeBoundary)",
            "Content-Type: text/html; charset=\"UTF-8\"",
            "Content-Transfer-Encoding: base64",
            "",
            Self.base64Lines(Data(html.utf8)),
            "--\(alternativeBoundary)--",
        ].joined(separator: "\r\n")

        var lines = headers
        if attachments.isEmpty {
            lines.append("Content-Type: multipart/alternative; boundary=\"\(alternativeBoundary)\"")
            lines.append("")
            lines.append(alternative)
        } else {
            let mixedBoundary = "mixed-\(boundarySeed)"
            lines.append("Content-Type: multipart/mixed; boundary=\"\(mixedBoundary)\"")
            lines.append("")
            lines.append("--\(mixedBoundary)")
            lines.append("Content-Type: multipart/alternative; boundary=\"\(alternativeBoundary)\"")
            lines.append("")
            lines.append(alternative)
            for attachment in attachments {
                let name = Self.encodedWord(attachment.filename).replacingOccurrences(of: "\"", with: "")
                lines.append("--\(mixedBoundary)")
                lines.append("Content-Type: \(attachment.mimeType); name=\"\(name)\"")
                lines.append("Content-Disposition: attachment; filename=\"\(name)\"")
                lines.append("Content-Transfer-Encoding: base64")
                lines.append("")
                lines.append(Self.base64Lines(attachment.data))
            }
            lines.append("--\(mixedBoundary)--")
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// The `raw` field for messages.send.
    var raw: String { Data(rfc822.utf8).base64URLEncodedString() }

    // MARK: - Encoding helpers

    static func addressList(_ contacts: [EmailContact]) -> String {
        contacts.map { contact in
            guard !contact.name.isEmpty, contact.name != contact.address else { return contact.address }
            let name = contact.name.allSatisfy(\.isASCII) ? "\"\(contact.name.replacingOccurrences(of: "\"", with: ""))\""
                                                         : encodedWord(contact.name)
            return "\(name) <\(contact.address)>"
        }.joined(separator: ", ")
    }

    /// RFC 2047 encoded-word for non-ASCII header text.
    static func encodedWord(_ text: String) -> String {
        guard !text.allSatisfy(\.isASCII) else { return text }
        return "=?UTF-8?B?\(Data(text.utf8).base64EncodedString())?="
    }

    static func base64Lines(_ data: Data) -> String {
        data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
    }
}
