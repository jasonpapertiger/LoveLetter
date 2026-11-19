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
    /// The message this answers or forwards, when it isn't simply the newest.
    var targetMessageId: String? = nil
    /// Editing a draft saved in Gmail: that draft message's id (saving updates it; sending replaces it).
    var gmailDraftMessageId: String? = nil
    /// Forward only: the quoted original, shown muted below the editor and included when sending.
    let quotedText: String?

    var toText: String
    var ccText: String
    /// Whether the To/Cc fields are expanded for editing (otherwise a single "To …" line).
    var showsFields: Bool
    /// The body as last synced from the editor (or restored from a draft). While typing, the editor's text view
    /// is the live copy; `syncBody` is pulled in when the body is needed (autosave, send, close).
    private(set) var body: RichText
    /// Cheap "anything written?" flag the editor keeps current on every keystroke.
    private(set) var hasBodyText: Bool
    /// Bumped when the body is replaced from outside the editor (draft restore, undo), so the editor reloads it.
    private(set) var bodyVersion = 0
    /// Set by the editor: reads its current text as RichText.
    @ObservationIgnored var bodyReader: (() -> RichText)?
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
        self.hasBodyText = !body.isBlank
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
        !toContacts.isEmpty && (hasBodyText || quotedText != nil || !attachments.isEmpty
                                || (mode == .new && !subject.trimmingCharacters(in: .whitespaces).isEmpty))
    }
    var isNewMessage: Bool { mode == .new }

    /// Anything worth keeping as a draft (a new message's To or Subject counts too).
    var hasContent: Bool {
        hasBodyText || !attachments.isEmpty
            || (isNewMessage && (!subject.trimmingCharacters(in: .whitespaces).isEmpty
                                 || !toText.trimmingCharacters(in: .whitespaces).isEmpty))
    }

    /// Set with a body replaced by a drafted reply: the editor registers one undo step back to this.
    var undoBodyOnNextLoad: RichText?

    /// Replaces the body from outside the editor; the editor reloads it.
    func replaceBody(_ body: RichText) {
        self.body = body
        hasBodyText = !body.isBlank
        bodyVersion += 1
    }

    /// Pulls the editor's current text into `body` (no reload).
    func syncBody() {
        guard let read = bodyReader?() else { return }
        if read != body { body = read }
        hasBodyText = !read.isBlank
    }

    func setHasBodyText(_ value: Bool) {
        if hasBodyText != value { hasBodyText = value }
    }
}

/// A sent message waiting out its undo window.
struct PendingSend: Equatable {
    let threadKey: String
    let messageId: String
}
