import Foundation

// Raw Gmail API v1 response types. Only the fields we use.

struct GmailProfile: Decodable, Sendable {
    let emailAddress: String
    let historyId: String?
}

struct GmailLabelList: Decodable, Sendable {
    let labels: [GmailLabel]?
}

struct GmailLabel: Decodable, Sendable {
    let id: String
    let name: String
    let type: String?
    let threadsUnread: Int?
    var messagesTotal: Int? = nil
    /// Conversations in the label (labels.get only; the Inbox's is fetched for its total).
    var threadsTotal: Int? = nil
}

struct GmailMessageIdList: Decodable, Sendable {
    struct Ref: Decodable, Sendable { let id: String }
    let messages: [Ref]?
    let nextPageToken: String?
}

struct GmailThreadList: Decodable, Sendable {
    let threads: [GmailThreadRef]?
    let nextPageToken: String?
    let resultSizeEstimate: Int?
}

struct GmailThreadRef: Decodable, Sendable {
    let id: String
    let snippet: String?
    let historyId: String?
}

struct GmailAttachmentBody: Decodable, Sendable {
    let size: Int?
    let data: String?
}

struct GmailSendAsList: Decodable, Sendable {
    let sendAs: [GmailSendAs]?
}

struct GmailSendAs: Decodable, Sendable {
    let sendAsEmail: String
    let displayName: String?
    let isPrimary: Bool?
    /// HTML.
    let signature: String?
}

struct GmailMessageRef: Decodable, Sendable {
    let id: String
    let threadId: String?
}

struct GmailThread: Codable, Sendable {
    let id: String
    let historyId: String?
    let messages: [GmailMessage]?
}

struct GmailMessage: Codable, Sendable {
    let id: String
    let threadId: String
    let labelIds: [String]?
    let snippet: String?
    let internalDate: String?
    let payload: GmailMessagePart?

    var date: Date {
        guard let internalDate, let ms = Double(internalDate) else { return .distantPast }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    func header(_ name: String) -> String? {
        payload?.headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

struct GmailMessagePart: Codable, Sendable {
    let partId: String?
    let mimeType: String?
    let filename: String?
    let headers: [GmailHeader]?
    let body: GmailBody?
    let parts: [GmailMessagePart]?
}

struct GmailHeader: Codable, Sendable {
    let name: String
    let value: String
}

struct GmailBody: Codable, Sendable {
    let size: Int?
    let data: String?
    let attachmentId: String?
}

enum GmailError: LocalizedError {
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .http(let status, let body):
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let error = obj["error"] as? [String: Any],
               let message = error["message"] as? String {
                return "Gmail error \(status): \(message)"
            }
            return "Gmail error \(status)"
        }
    }
}

struct GmailDraftList: Decodable, Sendable {
    struct Draft: Decodable, Sendable {
        struct Message: Decodable, Sendable { let id: String; let threadId: String? }
        let id: String
        let message: Message?
    }
    let drafts: [Draft]?
    let nextPageToken: String?
}
