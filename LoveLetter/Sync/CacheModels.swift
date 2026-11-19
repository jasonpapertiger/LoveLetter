import Foundation
import SwiftData

@Model
final class MailAccount {
    @Attribute(.unique) var email: String
    var addedAt: Date
    var needsReauth: Bool
    /// The name recipients see ("Name <email>"). Empty means just the address.
    var displayName: String = ""
    /// What this account is called here ("Work email"), shown instead of the address. Empty: the address.
    var nickname: String = ""
    /// Hidden: still signed in with its settings kept, but out of the sidebar, lists, counts and sync.
    var isHidden: Bool = false
    /// The user typed the name here; Gmail's sendAs name no longer overwrites it.
    var nameIsLocal: Bool = false
    /// Add the Gmail signature to new messages and replies.
    var includesSignature: Bool = false
    /// The signature as plain text (from Gmail's primary send-as identity), cached.
    var signature: String = ""

    init(email: String) {
        self.email = email
        self.addedAt = Date()
        self.needsReauth = false
    }
}

@Model
final class MailLabel {
    @Attribute(.unique) var key: String
    var accountEmail: String
    var labelId: String
    var name: String
    var isSystem: Bool
    var unreadCount: Int
    /// Conversations in it, from Gmail (the Inbox's only).
    var totalCount: Int = 0

    init(accountEmail: String, labelId: String, name: String, isSystem: Bool, unreadCount: Int) {
        self.key = MailLabel.key(accountEmail, labelId)
        self.accountEmail = accountEmail
        self.labelId = labelId
        self.name = name
        self.isSystem = isSystem
        self.unreadCount = unreadCount
    }

    static func key(_ account: String, _ labelId: String) -> String { "\(account)|\(labelId)" }
}

@Model
final class MailThread {
    @Attribute(.unique) var key: String
    var threadId: String
    var accountEmail: String
    var subject: String
    var snippet: String
    var participants: String
    var lastDate: Date
    var isUnread: Bool
    var isStarred: Bool
    /// Label ids wrapped in commas (",INBOX,UNREAD,") so predicates can use `contains`.
    var labelTokens: String
    var messageCount: Int
    var historyId: String
    /// A reply draft is saved for this thread (shown as a "Draft" marker on its card).
    var hasDraft: Bool = false
    /// The newest message is one I sent ("you replied").
    var lastFromMe: Bool = false

    init(accountEmail: String, threadId: String) {
        self.key = MailThread.key(accountEmail, threadId)
        self.threadId = threadId
        self.accountEmail = accountEmail
        self.subject = ""
        self.snippet = ""
        self.participants = ""
        self.lastDate = .distantPast
        self.isUnread = false
        self.isStarred = false
        self.labelTokens = ","
        self.messageCount = 0
        self.historyId = ""
    }

    static func key(_ account: String, _ threadId: String) -> String { "\(account)|\(threadId)" }
    static func token(_ labelId: String) -> String { ",\(labelId)," }

    var labelIds: [String] { labelTokens.split(separator: ",").map(String.init) }

    /// Writes only what changed: SwiftData notifies observers on every set, even with the same value.
    func setLabels(_ ids: [String]) {
        let tokens = "," + ids.joined(separator: ",") + ","
        guard tokens != labelTokens else { return }
        labelTokens = tokens
        let unread = ids.contains("UNREAD"), starred = ids.contains("STARRED")
        if isUnread != unread { isUnread = unread }
        if isStarred != starred { isStarred = starred }
    }
}

/// A locally autosaved reply/forward draft, one per thread.
@Model
final class ReplyDraft {
    @Attribute(.unique) var threadKey: String
    var mode: String
    var toText: String
    var ccText: String
    /// RichText as JSON.
    var bodyData: Data
    /// File paths of attachments.
    var attachmentPaths: [String]
    /// New messages only: the subject and sending account.
    var subject: String = ""
    var accountEmail: String = ""
    /// Reply / forward of one particular message in the thread (nil: the newest).
    var targetMessageId: String? = nil
    var updatedAt: Date

    init(threadKey: String, mode: String, toText: String, ccText: String, bodyData: Data, attachmentPaths: [String]) {
        self.threadKey = threadKey
        self.mode = mode
        self.toText = toText
        self.ccText = ccText
        self.bodyData = bodyData
        self.attachmentPaths = attachmentPaths
        self.updatedAt = Date()
    }
}
