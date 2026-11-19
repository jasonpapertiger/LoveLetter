import Foundation

/// Google contacts for suggesting recipients (People API, read only): your contacts and "other contacts" (people
/// you've emailed). Asked for once per account; refreshed daily with sync tokens. Names and addresses only.
enum GoogleContacts {
    static let contactsScope = "https://www.googleapis.com/auth/contacts.readonly"
    static let otherContactsScope = "https://www.googleapis.com/auth/contacts.other.readonly"
    static let scopes = [contactsScope, otherContactsScope]
    static let base = URL(string: "https://people.googleapis.com/v1/")!
    static let pageSize = 1000
    static let refreshInterval: TimeInterval = 60 * 60 * 24

    struct Page: Decodable, Sendable {
        let connections: [Entry]?
        let otherContacts: [Entry]?
        let nextPageToken: String?
        let nextSyncToken: String?
    }

    struct Entry: Decodable, Sendable {
        struct Name: Decodable, Sendable { let displayName: String? }
        struct Address: Decodable, Sendable { let value: String? }
        struct Metadata: Decodable, Sendable { let deleted: Bool? }
        let names: [Name]?
        let emailAddresses: [Address]?
        let metadata: Metadata?

        var contacts: [EmailContact] {
            let name = names?.first?.displayName ?? ""
            return (emailAddresses ?? []).compactMap(\.value).filter { $0.contains("@") }
                .map { EmailContact(name: name, address: $0.lowercased()) }
        }
        var isDeleted: Bool { metadata?.deleted ?? false }
    }

    /// What one fetch brought: people to add, addresses to drop (a sync can report deletions), the next tokens.
    struct Result: Sendable {
        var added: [EmailContact] = []
        var removed: [String] = []
        var syncTokens: [String: String] = [:]
        /// A full fetch (no token, or an expired one): what's there replaces what was.
        var isFull = false
    }

    enum List: String, CaseIterable, Sendable {
        case connections, otherContacts

        var path: String { self == .connections ? "people/me/connections" : "otherContacts" }
        var fieldsParameter: String { self == .connections ? "personFields" : "readMask" }
    }

    /// One list, every page; with a sync token only the changes. An expired token (HTTP 410) starts over.
    static func fetch(_ list: List, account: String, syncToken: String?) async throws -> (Result, Bool) {
        var result = Result()
        var pageToken: String?
        var token = syncToken
        var full = syncToken == nil
        while true {
            var components = URLComponents(url: base.appendingPathComponent(list.path), resolvingAgainstBaseURL: false)!
            var items = [URLQueryItem(name: list.fieldsParameter, value: "names,emailAddresses"),
                         URLQueryItem(name: "pageSize", value: String(pageSize)),
                         URLQueryItem(name: "requestSyncToken", value: "true")]
            if let token { items.append(URLQueryItem(name: "syncToken", value: token)) }
            if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            components.queryItems = items
            let page: Page
            do {
                page = try await GmailClient(email: account).send(URLRequest(url: components.url!))
            } catch GmailError.http(410, _) where token != nil {
                // The sync token expired (they last a week): fetch everything again.
                token = nil; pageToken = nil; full = true; result = Result()
                continue
            }
            for entry in (page.connections ?? []) + (page.otherContacts ?? []) {
                if entry.isDeleted { result.removed += entry.contacts.map(\.address) } else { result.added += entry.contacts }
            }
            pageToken = page.nextPageToken
            if pageToken == nil {
                if let next = page.nextSyncToken { result.syncTokens[list.rawValue] = next }
                break
            }
        }
        result.isFull = full
        return (result, full)
    }
}
