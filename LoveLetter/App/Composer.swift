import Foundation
import Observation

/// The inline reply / reply-all / forward being written in the reading pane. Pure state; AppModel owns the intents.
@Observable
@MainActor
final class Composer: Identifiable {
    enum Mode: String, Codable { case reply, replyAll, forward, new }

    /// Draft / composer key for a new message (not tied to a thread).
    static let newMessageKey = "new"

    let id = UUID()
    let threadKey: String
    let accountEmail: String
    let mode: Mode
    var subject: String
    /// The message being answered (Message-ID and References for threading).
    let inReplyTo: String?
    let references: String?
    /// Forward only: the quoted original, shown muted below the editor and included when sending.
    let quotedText: String?

    var toText: String
    var ccText: String
    /// Whether the To/Cc fields are expanded for editing (otherwise a single "To …" line).
    var showsFields: Bool
    var body: RichText
    var attachments: [URL]

    init(threadKey: String, accountEmail: String, mode: Mode, subject: String, inReplyTo: String?, references: String?,
         quotedText: String?, to: [EmailContact], cc: [EmailContact], body: RichText = RichText(), attachments: [URL] = []) {
        self.threadKey = threadKey
        self.accountEmail = accountEmail
        self.mode = mode
        self.subject = subject
        self.inReplyTo = inReplyTo
        self.references = references
        self.quotedText = quotedText
        self.toText = to.map(\.headerValue).joined(separator: ", ")
        self.ccText = cc.map(\.headerValue).joined(separator: ", ")
        self.showsFields = mode == .forward || mode == .new
        self.body = body
        self.attachments = attachments
    }

    var toContacts: [EmailContact] { EmailContact.list(toText) }
    var ccContacts: [EmailContact] { EmailContact.list(ccText) }

    /// "To Mara Ellison", "To Ana Ruiz, Theo Park", "To Ana Ruiz, Theo Park and 3 others".
    var recipientSummary: String {
        let names = (toContacts + ccContacts).map(\.displayName)
        guard !names.isEmpty else { return "To\u{2026}" }
        if names.count <= 3 { return "To " + names.joined(separator: ", ") }
        return "To " + names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) others"
    }

    var canSend: Bool {
        !toContacts.isEmpty && (!body.isBlank || quotedText != nil || !attachments.isEmpty
                                || (mode == .new && !subject.trimmingCharacters(in: .whitespaces).isEmpty))
    }
    var isNewMessage: Bool { mode == .new }
}

/// A sent message waiting out its undo window.
struct PendingSend: Equatable {
    let threadKey: String
    let messageId: String
}
