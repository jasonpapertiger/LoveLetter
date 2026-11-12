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
