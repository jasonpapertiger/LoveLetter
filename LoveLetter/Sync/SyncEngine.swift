import Foundation
import SwiftData

/// Pulls labels and thread metadata from Gmail into the SwiftData cache.
/// Runs on the main actor so @Query views update immediately; network work is async and doesn't block.
@MainActor
final class SyncEngine {
    private let context: ModelContext
    private let concurrency = 8

    init(context: ModelContext) {
        self.context = context
    }

    func syncLabels(for email: String) async throws {
        let client = GmailClient(email: email)
        var remote = try await client.labels()
        // labels.list omits counts; fetch the inbox count so the sidebar can show it.
        if let index = remote.firstIndex(where: { $0.id == "INBOX" }),
           let inbox = try? await client.label(id: "INBOX") {
            remote[index] = inbox
        }

        let existing = try context.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.accountEmail == email }))
        var byId = Dictionary(uniqueKeysWithValues: existing.map { ($0.labelId, $0) })

        for label in remote {
            let name = LabelCatalog.displayName(for: label.id, fallback: label.name)
            if let cached = byId.removeValue(forKey: label.id) {
                cached.name = name
                cached.unreadCount = label.threadsUnread ?? cached.unreadCount
            } else {
                context.insert(MailLabel(accountEmail: email, labelId: label.id, name: name,
                                         isSystem: label.type == "system", unreadCount: label.threadsUnread ?? 0))
            }
        }
        byId.values.forEach { context.delete($0) }
        try context.save()
    }

    /// Fetches the newest page of threads for a label (and/or Gmail query) and upserts them.
    @discardableResult
    func syncThreads(for email: String, labelId: String?, query: String? = nil, maxResults: Int = 50) async throws -> [String] {
        let client = GmailClient(email: email)
        let list = try await client.listThreads(labelIds: labelId.map { [$0] } ?? [], query: query, maxResults: maxResults)
        let refs = list.threads ?? []
        let threads = try await fetchThreads(refs.map(\.id), client: client)

        for thread in threads { upsert(thread, account: email) }

        // Threads we have cached under this label that Gmail no longer lists there were archived/moved elsewhere.
        if let labelId, query == nil {
            let fetched = Set(refs.map(\.id))
            let oldest = threads.compactMap { $0.messages?.last?.date }.min() ?? .distantPast
            let pageIsComplete = list.nextPageToken == nil
            let token = MailThread.token(labelId)
            let cached = try context.fetch(FetchDescriptor<MailThread>(
                predicate: #Predicate { $0.accountEmail == email && $0.labelTokens.contains(token) }))
            for thread in cached where !fetched.contains(thread.threadId) && (pageIsComplete || thread.lastDate >= oldest) {
                thread.setLabels(thread.labelIds.filter { $0 != labelId })
            }
        }
        try context.save()
        return refs.map(\.id)
    }

    func deleteCache(for email: String) throws {
        try context.delete(model: MailThread.self, where: #Predicate { $0.accountEmail == email })
        try context.delete(model: MailLabel.self, where: #Predicate { $0.accountEmail == email })
        try context.save()
    }

    // MARK: - Private

    private func fetchThreads(_ ids: [String], client: GmailClient) async throws -> [GmailThread] {
        let limit = concurrency
        return try await withThrowingTaskGroup(of: GmailThread.self) { group in
            var results: [GmailThread] = []
            var iterator = ids.makeIterator()
            for _ in 0..<limit {
                guard let id = iterator.next() else { break }
                group.addTask { try await client.thread(id: id) }
            }
            while let thread = try await group.next() {
                results.append(thread)
                if let id = iterator.next() {
                    group.addTask { try await client.thread(id: id) }
                }
            }
            return results
        }
    }

    private func upsert(_ remote: GmailThread, account: String) {
        let messages = remote.messages ?? []
        guard let first = messages.first, let last = messages.last else { return }

        let key = MailThread.key(account, remote.id)
        let thread: MailThread
        if let existing = try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first {
            thread = existing
        } else {
            thread = MailThread(accountEmail: account, threadId: remote.id)
            context.insert(thread)
        }

        thread.subject = first.header("Subject").flatMap { $0.isEmpty ? nil : $0 } ?? "(no subject)"
        thread.snippet = (last.snippet ?? "").htmlEntitiesDecoded
        thread.participants = participants(messages, me: account)
        thread.lastDate = last.date
        thread.messageCount = messages.count
        thread.historyId = remote.historyId ?? ""
        thread.setLabels(Set(messages.flatMap { $0.labelIds ?? [] }).sorted())
    }

    private func participants(_ messages: [GmailMessage], me: String) -> String {
        var seen = Set<String>()
        var names: [String] = []
        for message in messages {
            guard let from = message.header("From") else { continue }
            let address = EmailAddress.address(from)
            guard seen.insert(address).inserted else { continue }
            names.append(address == me ? "me" : EmailAddress.displayName(from))
        }
        return names.joined(separator: ", ")
    }
}
