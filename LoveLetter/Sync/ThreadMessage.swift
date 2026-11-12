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
    let bodyText: String

    // Reply metadata (filled for Gmail messages; demo messages derive what they need).
    var fromContact: EmailContact? = nil
    var replyToContact: EmailContact? = nil
    var toContacts: [EmailContact] = []
    var ccContacts: [EmailContact] = []
    /// RFC 5322 Message-ID header, with angle brackets.
    var messageIdHeader: String? = nil
    var references: String? = nil
    var subject: String? = nil

    var isFromMe: Bool { from == "me" }

    /// Body split on blank lines, trimmed, empty paragraphs dropped.
    var paragraphs: [String] {
        bodyText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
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
            case ",", ";" where !inQuotes && !inAngle:
                parts.append(current); current = ""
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
