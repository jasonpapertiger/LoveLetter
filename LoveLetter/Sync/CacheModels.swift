import Foundation
import SwiftData

@Model
final class MailAccount {
    @Attribute(.unique) var email: String
    var addedAt: Date
    var needsReauth: Bool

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

    func setLabels(_ ids: [String]) {
        labelTokens = "," + ids.joined(separator: ",") + ","
        isUnread = ids.contains("UNREAD")
        isStarred = ids.contains("STARRED")
    }
}
