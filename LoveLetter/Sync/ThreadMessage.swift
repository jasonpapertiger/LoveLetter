import Foundation

/// One message of an open conversation, ready for the reading pane.
struct ThreadMessage: Identifiable, Hashable, Sendable {
    let id: String
    /// Display name of the sender ("Mara Ellison", or "me").
    let from: String
    /// Display names of the recipients, comma separated.
    let to: String
    let date: Date
    /// Plain text body. Paragraphs are separated by blank lines.
    var bodyText: String
    /// The HTML body, when the message is better read as HTML (newsletters, receipts, HTML-only mail).
    var bodyHTML: String? = nil
    var attachments: [MessageAttachment] = []
    /// Unread when the conversation was opened (opens expanded).
    var isUnread = false

    // Reply metadata (filled for Gmail messages; demo messages derive what they need).
    var fromContact: EmailContact? = nil
    var replyToContact: EmailContact? = nil
    var toContacts: [EmailContact] = []
    var ccContacts: [EmailContact] = []
    /// Only on your own sent mail (Gmail keeps the Bcc header there).
    var bccContacts: [EmailContact] = []
    /// RFC 5322 Message-ID header, with angle brackets.
    var messageIdHeader: String? = nil
    var references: String? = nil
    var subject: String? = nil
    /// The list's unsubscribe options (newsletters), from List-Unsubscribe / List-Unsubscribe-Post.
    var unsubscribe: ListUnsubscribe? = nil
    /// A draft saved in Gmail (here, in Gmail on the web, or another app): not sent.
    var isDraft = false

    var isFromMe: Bool { from == "me" }

    /// Several recipients (worth a "to …" line under the sender).
    var hasSeveralRecipients: Bool { toDetails.count + ccContacts.count + bccContacts.count > 1 }

    /// "to Mara, Rowan, cc Theo"
    var recipientsLine: String {
        var line = "to " + toDetails.map(\.displayName).joined(separator: ", ")
        if !ccContacts.isEmpty { line += ", cc " + ccContacts.map(\.displayName).joined(separator: ", ") }
        return line
    }

    // Details (click the sender): full names and addresses. Demo messages only have names; their addresses are
    // made up the way replies make them (first name @example.com).
    var fromDetail: EmailContact { fromContact ?? EmailContact.named(from) }
    var toDetails: [EmailContact] {
        toContacts.isEmpty ? to.components(separatedBy: ", ").filter { !$0.isEmpty }.map(EmailContact.named) : toContacts
    }

    /// The start of the body on one line (paragraphs run together), for a collapsed message.
    var oneLine: String {
        var text = ""
        for paragraph in paragraphs {
            text += (text.isEmpty ? "" : " ") + paragraph.replacingOccurrences(of: "\n", with: " ")
            if text.count > 160 { break }
        }
        return text
    }

    /// Earlier messages quoted at the end of this one ("On … wrote:" onward, or a trailing "> " block), if any.
    var quotedHistory: String? { QuotedHistory.split(bodyText).quoted }

    /// The message's own words, split on blank lines (quoted history removed; see `quotedHistory`).
    /// Hard-wrapped lines are joined back into paragraphs (see `PlainTextReflow`); breaks that were meant stay "\n".
    var paragraphs: [String] { QuotedHistory.paragraphs(bodyText) }
}

/// The conversation shown in the reading pane.
struct OpenThread: Equatable {
    let key: String
    let subject: String
    var messages: [ThreadMessage]
    var isLoading: Bool
}

/// A person on a message: display name and address.
struct EmailContact: Hashable, Sendable, Codable {
    let name: String
    let address: String

    /// "Mara Ellison <mara@example.com>", or just the address when there's no name.
    var headerValue: String {
        guard !name.isEmpty, name != address else { return address }
        let needsQuotes = name.contains { ",;:<>@\"".contains($0) }
        return needsQuotes ? "\"\(name.replacingOccurrences(of: "\"", with: ""))\" <\(address)>" : "\(name) <\(address)>"
    }

    var displayName: String { name.isEmpty ? address : name }

    /// A contact from a display name alone (demo mail): "Mara Ellison" → mara@example.com; "me" has no address shown.
    static func named(_ name: String) -> EmailContact {
        guard name != "me" else { return EmailContact(name: "me", address: "") }
        let slug = name.lowercased().split(separator: " ").first.map(String.init) ?? "someone"
        return EmailContact(name: name, address: "\(slug.filter { $0.isLetter || $0.isNumber })@example.com")
    }

    /// Parses a header like `"Doe, Jane" <jane@x.com>, bob@y.com` (commas inside quotes are kept).
    static func list(_ header: String?) -> [EmailContact] {
        guard let header, !header.isEmpty else { return [] }
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        var inAngle = false
        for char in header {
            switch char {
            case "\"": inQuotes.toggle(); current.append(char)
            case "<": inAngle = true; current.append(char)
            case ">": inAngle = false; current.append(char)
            case ",", ";":
                // Separators only count outside quotes and angle brackets ("Doe, Jane" <j@x.com>).
                if inQuotes || inAngle { current.append(char) } else { parts.append(current); current = "" }
            default: current.append(char)
            }
        }
        parts.append(current)
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .compactMap { part in
                let address = EmailAddress.address(part)
                guard address.contains("@") else { return nil }
                let name = EmailAddress.displayName(part)
                return EmailContact(name: name == address ? "" : name, address: address)
            }
    }
}

/// Finds quoted history at the end of a plain-text body so it can be folded away.
enum QuotedHistory {
    private final class Box: NSObject {
        let main: String, quoted: String?
        init(_ main: String, _ quoted: String?) { self.main = main; self.quoted = quoted }
    }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 500
        return cache
    }()

    private final class Paragraphs: NSObject {
        let value: [String]
        init(_ value: [String]) { self.value = value }
    }
    nonisolated(unsafe) private static let paragraphCache: NSCache<NSString, Paragraphs> = {
        let cache = NSCache<NSString, Paragraphs>()
        cache.countLimit = 500
        return cache
    }()

    /// The message's own words as reflowed paragraphs (cached: views ask on every update).
    static func paragraphs(_ body: String) -> [String] {
        if let hit = paragraphCache.object(forKey: body as NSString) { return hit.value }
        let value = PlainTextReflow.paragraphs(split(body).main)
        paragraphCache.setObject(Paragraphs(value), forKey: body as NSString)
        return value
    }

    /// Splits once per body (cached): views ask for the paragraphs and the quote on every update.
    static func split(_ body: String) -> (main: String, quoted: String?) {
        if let hit = cache.object(forKey: body as NSString) { return (hit.main, hit.quoted) }
        let result = computeSplit(body)
        cache.setObject(Box(result.main, result.quoted), forKey: body as NSString)
        return result
    }

    private static func computeSplit(_ body: String) -> (main: String, quoted: String?) {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let start = startIndex(lines) else { return (body, nil) }
        let main = lines[..<start].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let quoted = lines[start...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing but a quote: show it as the message rather than folding everything away.
        guard !main.isEmpty, !quoted.isEmpty else { return (body, nil) }
        return (main, quoted)
    }

    private static func startIndex(_ lines: [String]) -> Int? {
        func trimmed(_ i: Int) -> String { lines[i].trimmingCharacters(in: .whitespaces) }
        // "On Tue, Nov 10, 2026 at 7:14 PM Mara <mara@x.com> wrote:" (sometimes wrapped over two lines),
        // "-----Original Message-----", or Outlook's "From: … / Sent: …" header block.
        for i in lines.indices {
            let line = trimmed(i)
            // The "-- " signature delimiter (and what follows: the signature, then any quoted history).
            if lines[i] == "-- " || line == "--", i > 0 { return i }
            if line.hasPrefix("On ") && line.hasSuffix("wrote:") { return i }
            if line.hasPrefix("On "), i + 1 < lines.count, trimmed(i + 1).hasSuffix("wrote:"),
               !trimmed(i + 1).hasPrefix(">") { return i }
            if line.range(of: "^-{2,}\\s*Original Message\\s*-{2,}$", options: [.regularExpression, .caseInsensitive]) != nil { return i }
            if line.hasPrefix("From: "), i + 1 < lines.count,
               ["Sent: ", "Date: "].contains(where: { trimmed(i + 1).hasPrefix($0) }) { return i }
        }
        // A trailing block where every non-empty line starts with ">".
        var start: Int?
        for i in lines.indices.reversed() {
            let line = trimmed(i)
            if line.isEmpty { continue }
            if line.hasPrefix(">") { start = i } else { break }
        }
        return start
    }
}

/// A file attached to a received message. Gmail attachments are fetched on demand; demo ones are bundled.
struct MessageAttachment: Identifiable, Hashable, Sendable {
    let id: String
    let filename: String
    let mimeType: String
    let size: Int
    var gmailMessageId: String? = nil
    var gmailAttachmentId: String? = nil
    /// Demo only: a file in Resources/Samples.
    var bundledName: String? = nil
    /// The part's Content-ID (without <>): HTML shows it with src="cid:…".
    var contentId: String? = nil
    /// Small parts come with their bytes (base64url) instead of an attachment id.
    var inlineData: String? = nil

    var isImage: Bool {
        mimeType.lowercased().hasPrefix("image/")
            || ["jpg", "jpeg", "png", "gif", "heic", "webp"].contains((filename as NSString).pathExtension.lowercased())
    }
}

/// Where a message's attachments go: pictures the HTML already places (by cid) aren't repeated; other pictures
/// show in the body at reading width; everything else is a chip at the end.
enum AttachmentLayout {
    static func referencedIds(in html: String?) -> Set<String> {
        guard let html else { return [] }
        var ids = Set<String>()
        let pattern = try? NSRegularExpression(pattern: "cid:([^\"'\\s>)]+)", options: .caseInsensitive)
        for match in pattern?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? [] {
            if let range = Range(match.range(at: 1), in: html) {
                ids.insert(String(html[range]).removingPercentEncoding?.lowercased() ?? String(html[range]).lowercased())
            }
        }
        return ids
    }

    static func split(_ attachments: [MessageAttachment], html: String?) -> (images: [MessageAttachment], files: [MessageAttachment]) {
        let placed = referencedIds(in: html)
        let unplaced = attachments.filter { !placed.contains(($0.contentId ?? "").lowercased()) || $0.contentId == nil }
        return (unplaced.filter(\.isImage), unplaced.filter { !$0.isImage })
    }

    /// cid: references point at the app's own scheme, which serves the attachment (fetched on demand, cached).
    static let scheme = "ll-cid"
    static func rewritingContentIds(_ html: String) -> String {
        html.replacingOccurrences(of: "([\"'(=])\\s*cid:", with: "$1\(scheme):", options: [.regularExpression, .caseInsensitive])
    }

    /// "Report.pdf", "Report 2.pdf"…: a name not yet taken in the folder.
    static func availableName(_ name: String, in folder: URL, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let clean = name.replacingOccurrences(of: "/", with: "-")
        var candidate = folder.appendingPathComponent(clean)
        let base = (clean as NSString).deletingPathExtension, ext = (clean as NSString).pathExtension
        var n = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
