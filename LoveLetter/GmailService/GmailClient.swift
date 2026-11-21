import Foundation

/// Thin Gmail REST client for one account. Handles auth headers, 401 refresh, and rate-limit retries.
struct GmailClient: Sendable {
    let email: String
    var tokens: TokenProvider = .shared

    private static let base = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/")!

    static let metadataHeaders = ["From", "To", "Cc", "Subject", "Date", "Message-ID", "References", "Reply-To"]

    // MARK: - Endpoints

    func profile() async throws -> GmailProfile {
        try await get("profile")
    }

    /// Send-as identities (the primary one carries the user's display name).
    func sendAs() async throws -> [GmailSendAs] {
        let list: GmailSendAsList = try await get("settings/sendAs")
        return list.sendAs ?? []
    }

    func labels() async throws -> [GmailLabel] {
        let list: GmailLabelList = try await get("labels")
        return list.labels ?? []
    }

    func label(id: String) async throws -> GmailLabel {
        try await get("labels/\(id)")
    }

    func listThreads(labelIds: [String] = [], query: String? = nil, pageToken: String? = nil, maxResults: Int = 50) async throws -> GmailThreadList {
        var items = [URLQueryItem(name: "maxResults", value: String(maxResults))]
        items += labelIds.map { URLQueryItem(name: "labelIds", value: $0) }
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        return try await get("threads", query: items)
    }

    /// format: "metadata" (headers only, for lists) or "full" (bodies, for reading).
    func thread(id: String, format: String = "metadata") async throws -> GmailThread {
        var items = [URLQueryItem(name: "format", value: format)]
        if format == "metadata" {
            items += Self.metadataHeaders.map { URLQueryItem(name: "metadataHeaders", value: $0) }
        }
        return try await get("threads/\(id)", query: items)
    }

    /// An attachment's bytes.
    func attachment(messageId: String, attachmentId: String) async throws -> Data {
        let body: GmailAttachmentBody = try await get("messages/\(messageId)/attachments/\(attachmentId)")
        guard let data = Data(base64URLEncoded: body.data ?? "") else { throw GmailError.http(0, "Attachment data was unreadable") }
        return data
    }

    /// Adds and removes labels on every message in a thread (archive = remove INBOX, star, read/unread).
    func modifyThread(id: String, add: [String] = [], remove: [String] = []) async throws {
        var request = URLRequest(url: Self.base.appendingPathComponent("threads/\(id)/modify"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["addLabelIds": add, "removeLabelIds": remove])
        _ = try await sendRaw(request)
    }

    func trashThread(id: String) async throws {
        var request = URLRequest(url: Self.base.appendingPathComponent("threads/\(id)/trash"))
        request.httpMethod = "POST"
        _ = try await sendRaw(request)
    }

    /// Message ids matching a search, a page at a time.
    func listMessageIds(query: String, pageToken: String? = nil) async throws -> GmailMessageIdList {
        var items = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "maxResults", value: "500")]
        if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        return try await get("messages", query: items)
    }

    /// Deletes messages for good (up to 1000 per call). Needs the full mail scope.
    func batchDelete(messageIds: [String]) async throws {
        var request = URLRequest(url: Self.base.appendingPathComponent("messages/batchDelete"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["ids": messageIds])
        _ = try await sendRaw(request)
    }

    /// Deletes a whole conversation for good. Needs the full mail scope.
    func deleteThread(id: String) async throws {
        var request = URLRequest(url: Self.base.appendingPathComponent("threads/\(id)"))
        request.httpMethod = "DELETE"
        _ = try await sendRaw(request)
    }

    /// Blocks a sender ("ann@example.com") or domain ("@example.com"): a filter that keeps their mail out of the
    /// Inbox, in Spam. If Gmail refuses SPAM in a filter, it falls back to Trash, as Gmail's own Block does.
    func createSpamFilter(from: String) async throws {
        func create(add: String) async throws {
            var request = URLRequest(url: Self.base.appendingPathComponent("settings/filters"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = ["criteria": ["from": from],
                                       "action": ["addLabelIds": [add], "removeLabelIds": ["INBOX"]]]
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            _ = try await sendRaw(request)
        }
        do {
            try await create(add: "SPAM")
        } catch GmailError.http(400, _) {
            try await create(add: "TRASH")
        }
    }

    // MARK: Drafts

    /// The draft id for a draft message (drafts.list, a page at a time, until it's found).
    func draftId(forMessage messageId: String) async throws -> String? {
        var page: String?
        repeat {
            var items = [URLQueryItem(name: "maxResults", value: "500")]
            if let page { items.append(URLQueryItem(name: "pageToken", value: page)) }
            let list: GmailDraftList = try await get("drafts", query: items)
            if let match = list.drafts?.first(where: { $0.message?.id == messageId }) { return match.id }
            page = list.nextPageToken
        } while page != nil
        return nil
    }

    /// Replaces a draft's message (users.drafts.update).
    func updateDraft(id: String, raw: String, threadId: String?) async throws {
        var message: [String: String] = ["raw": raw]
        if let threadId { message["threadId"] = threadId }
        var request = URLRequest(url: Self.base.appendingPathComponent("drafts/\(id)"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["id": id, "message": message])
        _ = try await sendRaw(request)
    }

    /// Deletes a draft for good (users.drafts.delete).
    func deleteDraft(id: String) async throws {
        var request = URLRequest(url: Self.base.appendingPathComponent("drafts/\(id)"))
        request.httpMethod = "DELETE"
        _ = try await sendRaw(request)
    }

    /// Out of Trash (it goes back to its other labels; the caller adds INBOX).
    func untrashThread(id: String) async throws {
        var request = URLRequest(url: Self.base.appendingPathComponent("threads/\(id)/untrash"))
        request.httpMethod = "POST"
        _ = try await sendRaw(request)
    }

    /// Sends a complete RFC 5322 message (already base64url encoded) into a thread.
    @discardableResult
    func send(raw: String, threadId: String?) async throws -> GmailMessageRef {
        var body: [String: String] = ["raw": raw]
        if let threadId { body["threadId"] = threadId }
        var request = URLRequest(url: Self.base.appendingPathComponent("messages/send"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await send(request)
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        var components = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        return try await send(URLRequest(url: components.url!))
    }

    func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data = try await sendRaw(request)
        return try JSONDecoder().decode(T.self, from: data)
    }

    func sendRaw(_ request: URLRequest) async throws -> Data {
        var refreshed = false
        var attempt = 0
        while true {
            var req = request
            let token = try await tokens.accessToken(for: email)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0

            if (200..<300).contains(status) { return data }
            if status == 401 && !refreshed {
                refreshed = true
                _ = try await tokens.accessToken(for: email, forceRefresh: true)
                continue
            }
            // Still refused with a fresh token: the sign-in itself is no good any more.
            if status == 401 { throw AuthError.signedOut(email) }
            if (status == 429 || status >= 500) && attempt < 3 {
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(pow(2.0, Double(attempt)) * 500_000_000))
                continue
            }
            throw GmailError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }
}

/// What syncing reads from Gmail (so tests can stand in a fake). Reading only: nothing here writes to Gmail.
protocol GmailThreadSource: Sendable {
    func listThreads(labelIds: [String], query: String?, pageToken: String?, maxResults: Int) async throws -> GmailThreadList
    func thread(id: String, format: String) async throws -> GmailThread
}

extension GmailClient: GmailThreadSource {}

/// What triage and label changes write to Gmail (so tests can stand in a fake that behaves like Gmail).
protocol GmailThreadWriter: Sendable {
    func modifyThread(id: String, add: [String], remove: [String]) async throws
    func trashThread(id: String) async throws
    func untrashThread(id: String) async throws
    func deleteThread(id: String) async throws
    func label(id: String) async throws -> GmailLabel
}

extension GmailClient: GmailThreadWriter {}
