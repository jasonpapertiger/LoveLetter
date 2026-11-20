import Foundation

/// What the thread list is showing: one label across all accounts, or one label in one account.
enum Mailbox: Hashable {
    case unified(labelId: String)
    case account(email: String, labelId: String)

    var labelId: String {
        switch self {
        case .unified(let id), .account(_, let id): id
        }
    }

    var accountEmail: String? {
        if case .account(let email, _) = self { return email }
        return nil
    }

    static let unifiedInbox = Mailbox.unified(labelId: "INBOX")
}

/// Which Gmail labels appear in the sidebar, in what order, under what names.
enum LabelCatalog {
    static let systemOrder = ["INBOX", "PITCHES", "STARRED", "IMPORTANT", "SENT", "DRAFT", "ARCHIVE", "SPAM", "TRASH"]
    static let unifiedLabels = ["INBOX", "PITCHES", "STARRED", "SENT", "DRAFT", "SCHEDULED", "ARCHIVE", "SPAM", "TRASH"]
    /// Not a Gmail label: everything out of the Inbox that isn't in Trash or Spam (Gmail's archived mail).
    static let archive = "ARCHIVE"
    /// LoveLetter's own: cold pitches sorted out of the Inbox on this Mac (Gmail never sees it).
    static let pitches = "PITCHES"
    /// LoveLetter's own: the Assistant page (a day planner drawn from the Inbox).
    static let assistant = "ASSISTANT"
    static let archiveQuery = "-in:inbox -in:trash -in:spam -in:drafts"

    /// What to ask Gmail for to fill a mailbox: a label, a search, or nothing (Scheduled is our own send-later
    /// queue, kept on this Mac).
    enum GmailRequest: Equatable {
        case label(String)
        case query(String)
    }

    static func gmailRequest(for labelId: String) -> GmailRequest? {
        switch labelId {
        case "SCHEDULED": nil
        case archive: .query(archiveQuery)
        case pitches, assistant: .label("INBOX")
        default: .label(labelId)
        }
    }

    static let hidden: Set<String> = ["UNREAD", "CHAT", "CATEGORY_PERSONAL", "CATEGORY_SOCIAL",
                                      "CATEGORY_PROMOTIONS", "CATEGORY_UPDATES", "CATEGORY_FORUMS"]

    static func displayName(for labelId: String, fallback: String) -> String {
        switch labelId {
        case "INBOX": "Inbox"
        case "STARRED": "Starred"
        case "IMPORTANT": "Important"
        case "SENT": "Sent"
        case "DRAFT": "Drafts"
        case "SCHEDULED": "Scheduled"
        case "ARCHIVE": "Archive"
        case "PITCHES": "Pitches"
        case "SPAM": "Spam"
        case "TRASH": "Trash"
        default: fallback
        }
    }

    static func isVisible(_ labelId: String) -> Bool { !hidden.contains(labelId) }

    /// System labels first in Gmail order, then user labels alphabetically.
    static func sorted(_ labels: [MailLabel]) -> [MailLabel] {
        labels.filter { isVisible($0.labelId) }.sorted { a, b in
            let ia = systemOrder.firstIndex(of: a.labelId) ?? Int.max
            let ib = systemOrder.firstIndex(of: b.labelId) ?? Int.max
            if ia != ib { return ia < ib }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}
