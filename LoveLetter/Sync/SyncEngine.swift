import CryptoKit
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
                if cached.name != name { cached.name = name }
                let unread = label.threadsUnread ?? cached.unreadCount
                if cached.unreadCount != unread { cached.unreadCount = unread }
                if let total = label.threadsTotal, cached.totalCount != total { cached.totalCount = total }
            } else {
                context.insert(MailLabel(accountEmail: email, labelId: label.id, name: name,
                                         isSystem: label.type == "system", unreadCount: label.threadsUnread ?? 0))
            }
        }
        // Archive and Pitches are LoveLetter's own (Gmail has no such labels): keep them.
        byId.values.filter { $0.labelId != LabelCatalog.archive && $0.labelId != LabelCatalog.pitches }
            .forEach { context.delete($0) }
        if context.hasChanges { try context.save() }
    }

    /// Threads to leave alone during a sync (an archive/delete waiting out its undo window).
    var protectedKeys: Set<String> = []
    /// Told about every thread fetched (the people in its headers feed recipient suggestions).
    var onThreads: ((String, [GmailThread]) -> Void)?
    /// Where thread lists and threads come from (Gmail; tests use a fake).
    var makeSource: (String) -> any GmailThreadSource = { GmailClient(email: $0) }

    /// Fetches the newest page of threads for a label (and/or Gmail query) and upserts them.
    @discardableResult
    func syncThreads(for email: String, labelId: String?, query: String? = nil, maxResults: Int = 50) async throws -> [String] {
        let client = makeSource(email)
        let list = try await client.listThreads(labelIds: labelId.map { [$0] } ?? [], query: query, pageToken: nil,
                                                maxResults: maxResults)
        let refs = list.threads ?? []
        // Only fetch threads that changed since we cached them (their historyId moves with every change).
        let cachedThreads = try context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.accountEmail == email }))
        let cachedById = Dictionary(cachedThreads.map { ($0.threadId, $0) }, uniquingKeysWith: { first, _ in first })
        let stale = refs.filter { ref in
            guard let cached = cachedById[ref.id], let history = ref.historyId else { return true }
            return cached.historyId != history
        }
        let threads = try await fetchThreads(stale.map(\.id), client: client)
        onThreads?(email, threads)
        // The account may have been removed while we were waiting on the network.
        guard try context.fetchCount(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })) > 0 else {
            return []
        }

        for thread in threads where !protectedKeys.contains(MailThread.key(email, thread.id)) {
            upsert(thread, account: email, existing: cachedById[thread.id])
        }

        // Threads we have cached under this label that Gmail no longer lists there were archived/moved elsewhere.
        if let labelId, query == nil {
            let fetched = Set(refs.map(\.id))
            let oldest = refs.compactMap { cachedById[$0.id]?.lastDate }.min()
                ?? threads.compactMap { $0.messages?.last?.date }.min() ?? .distantPast
            let pageIsComplete = list.nextPageToken == nil
            let token = MailThread.token(labelId)
            let cached = try context.fetch(FetchDescriptor<MailThread>(
                predicate: #Predicate { $0.accountEmail == email && $0.labelTokens.contains(token) }))
            for thread in cached where !fetched.contains(thread.threadId) && !protectedKeys.contains(thread.key)
                && (pageIsComplete || thread.lastDate >= oldest) {
                thread.setLabels(thread.labelIds.filter { $0 != labelId })
            }
        }
        if context.hasChanges { try context.save() }
        return refs.map(\.id)
    }

    /// Keeps only the newest `limit` threads of each mailbox for an account (a thread stays if it's among the newest
    /// of any of its mailboxes, Archive included). Local only: nothing in Gmail changes. Drafts, scheduled
    /// messages and threads waiting out an undo are kept.
    func trimCache(for email: String, limit: Int) throws {
        let threads = try context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.accountEmail == email },
                                                                    sortBy: [SortDescriptor(\.lastDate, order: .reverse)]))
        var keep = Set<String>()
        var counts: [String: Int] = [:]
        for thread in threads {
            let labels = thread.labelIds
            let archived = !labels.contains("INBOX") && !labels.contains("TRASH") && !labels.contains("SPAM")
            for label in labels + (archived ? [LabelCatalog.archive] : []) {
                let count = counts[label, default: 0]
                if count < limit { keep.insert(thread.key) }
                counts[label] = count + 1
            }
            if thread.hasDraft || labels.contains("DRAFT") || labels.contains(ScheduleBook.label)
                || protectedKeys.contains(thread.key) { keep.insert(thread.key) }
        }
        for thread in threads where !keep.contains(thread.key) { context.delete(thread) }
        if context.hasChanges { try context.save() }
    }

    func deleteCache(for email: String) throws {
        ThreadBodyCache.remove(account: email)
        try context.delete(model: MailThread.self, where: #Predicate { $0.accountEmail == email })
        try context.delete(model: MailLabel.self, where: #Predicate { $0.accountEmail == email })
        try context.save()
    }

    // MARK: - Private

    private func fetchThreads(_ ids: [String], client: any GmailThreadSource) async throws -> [GmailThread] {
        let limit = concurrency
        return try await withThrowingTaskGroup(of: GmailThread.self) { group in
            var results: [GmailThread] = []
            var iterator = ids.makeIterator()
            for _ in 0..<limit {
                guard let id = iterator.next() else { break }
                group.addTask { try await client.thread(id: id, format: "metadata") }
            }
            while let thread = try await group.next() {
                results.append(thread)
                if let id = iterator.next() {
                    group.addTask { try await client.thread(id: id, format: "metadata") }
                }
            }
            return results
        }
    }

    private func upsert(_ remote: GmailThread, account: String, existing: MailThread?) {
        let messages = remote.messages ?? []
        guard let first = messages.first, let last = messages.last else { return }

        let thread: MailThread
        if let existing {
            thread = existing
        } else {
            thread = MailThread(accountEmail: account, threadId: remote.id)
            context.insert(thread)
        }

        // Set only what changed, so unchanged threads don't re-render.
        func set<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<MailThread, Value>, _ value: Value) {
            if thread[keyPath: keyPath] != value { thread[keyPath: keyPath] = value }
        }
        set(\.subject, first.header("Subject").flatMap { $0.isEmpty ? nil : $0 } ?? "(no subject)")
        set(\.snippet, (last.snippet ?? "").htmlEntitiesDecoded)
        set(\.participants, participants(messages, me: account))
        set(\.lastDate, last.date)
        set(\.messageCount, messages.count)
        set(\.historyId, remote.historyId ?? "")
        // A draft isn't a reply: "you replied" follows the newest message actually sent.
        let lastSent = messages.last { !($0.labelIds ?? []).contains("DRAFT") } ?? last
        set(\.lastFromMe, lastSent.header("From").map { EmailAddress.address($0) == account } ?? false)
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

/// Conversations as Gmail last sent them (format=full), kept on this Mac in the app's Caches folder so opening one
/// again is instant. One file per thread, under a folder per account (named by a hash, not the address). Never sent
/// anywhere; removed with the account.
enum ThreadBodyCache {
    nonisolated(unsafe) static var directory: URL = {
        let base = LaunchMode.current.inMemory
            ? FileManager.default.temporaryDirectory.appendingPathComponent("LoveLetterTests-\(ProcessInfo.processInfo.processIdentifier)")
            : (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
        return base.appendingPathComponent("Conversations", isDirectory: true)
    }()

    private static func folder(_ account: String) -> URL {
        let digest = SHA256.hash(data: Data(account.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(String(digest.prefix(24)), isDirectory: true)
    }

    private static func file(_ account: String, _ threadId: String) -> URL {
        let safe = threadId.filter { $0.isLetter || $0.isNumber }
        return folder(account).appendingPathComponent(safe + ".json")
    }

    static func load(account: String, threadId: String) -> GmailThread? {
        guard let data = try? Data(contentsOf: file(account, threadId)) else { return nil }
        return try? JSONDecoder().decode(GmailThread.self, from: data)
    }

    static func save(_ thread: GmailThread, account: String) {
        guard let data = try? JSONEncoder().encode(thread) else { return }
        try? FileManager.default.createDirectory(at: folder(account), withIntermediateDirectories: true)
        try? data.write(to: file(account, thread.id), options: [.atomic, .completeFileProtection])
    }

    static func remove(account: String) {
        try? FileManager.default.removeItem(at: folder(account))
    }
}
