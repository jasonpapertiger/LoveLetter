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


/// A To / Cc field's text: whole addresses (shown as chips) and what's still being typed after them.
enum RecipientText {
    /// Splits on commas and semicolons outside quotes and angle brackets. The last piece, if it isn't a whole
    /// address yet, is what's being typed.
    static func split(_ text: String) -> (contacts: [EmailContact], pending: String) {
        var pieces: [String] = []
        var current = ""
        var inQuotes = false, inAngle = false
        for char in text {
            switch char {
            case "\"": inQuotes.toggle(); current.append(char)
            case "<": inAngle = true; current.append(char)
            case ">": inAngle = false; current.append(char)
            case ",", ";":
                if inQuotes || inAngle { current.append(char) } else { pieces.append(current); current = "" }
            default: current.append(char)
            }
        }
        pieces.append(current)
        let trimmed = pieces.map { $0.trimmingCharacters(in: .whitespaces) }
        var contacts: [EmailContact] = []
        var pending = ""
        for (index, piece) in trimmed.enumerated() where !piece.isEmpty {
            if let contact = contact(piece) { contacts.append(contact) } else if index == trimmed.count - 1 { pending = piece }
        }
        return (contacts, pending)
    }

    static func join(_ contacts: [EmailContact], pending: String) -> String {
        (contacts.map(\.headerValue) + (pending.isEmpty ? [] : [pending])).joined(separator: ", ")
    }

    /// One whole address ("ana@x.com", "Ana Ruiz <ana@x.com>"), or nil.
    static func contact(_ text: String) -> EmailContact? {
        let found = EmailContact.list(text)
        guard found.count == 1, let contact = found.first, isWholeAddress(contact.address) else { return nil }
        return contact
    }

    static func isWholeAddress(_ address: String) -> Bool {
        address.range(of: "^[^\\s@<>]+@[^\\s@<>]+\\.[a-zA-Z]{2,}$", options: .regularExpression) != nil
    }
}
