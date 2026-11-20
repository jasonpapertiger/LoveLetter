import Foundation
import SwiftData

/// The Assistant page: the shown account's Inbox, read on this Mac.
extension AppModel {
    var isAssistantOpen: Bool { selection?.labelId == LabelCatalog.assistant }

    func openAssistant() {
        guard let scope = sidebarScope else { return }
        select(.account(email: scope, labelId: LabelCatalog.assistant))
        loadAssistant()
    }

    /// What's on the page now (threads without a digest yet aren't shown: they fill in as they're worked out).
    var assistantPage: Assistant.Page {
        Assistant.page(threads: assistantThreads, digests: assistantDigests)
    }

    /// The Inbox's last two weeks for the shown account (pitches aside), newest first.
    func assistantSourceThreads(account: String, now: Date = Date()) -> [Assistant.Thread] {
        let token = MailThread.token("INBOX")
        let since = now.addingTimeInterval(-Double(Assistant.lookBackDays) * 86_400)
        var descriptor = FetchDescriptor<MailThread>(
            predicate: #Predicate { $0.accountEmail == account && $0.labelTokens.contains(token) && $0.lastDate >= since },
            sortBy: [SortDescriptor(\.lastDate, order: .reverse)])
        descriptor.fetchLimit = Assistant.digestLimit
        let threads = (try? modelContextForAssistant.fetch(descriptor)) ?? []
        return threads.filter { !isPitch($0.key) }.map { thread in
            Assistant.Thread(key: thread.key, historyId: thread.historyId, sender: Self.assistantSender(thread.participants),
                             subject: thread.subject, snippet: thread.snippet, date: thread.lastDate,
                             lastFromMe: thread.lastFromMe, isUnread: thread.isUnread)
        }
    }

    /// The first participant who isn't me.
    static func assistantSender(_ participants: String) -> String {
        var list = participants
        if list.hasPrefix("To ") { list.removeFirst(3) }
        return list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0 != "me" && !$0.isEmpty } ?? ""
    }

    /// Loads the page: cached digests at once, then the rest worked out one by one off the main thread.
    func loadAssistant(now: Date = Date()) {
        guard let account = sidebarScope else { return }
        let threads = assistantSourceThreads(account: account, now: now)
        assistantThreads = threads
        assistantTask?.cancel()
        let model = assistantModel, cache = assistantCache
        assistantTask = Task {
            let known = await cache.digests(for: threads, account: account)
            guard !Task.isCancelled else { return }
            assistantDigests = known
            let missing = threads.filter { known[$0.key] == nil }
            guard !missing.isEmpty else { return }
            assistantWorking = true
            defer { assistantWorking = false }
            for thread in missing {
                guard !Task.isCancelled else { return }
                let digest = await Task.detached(priority: .utility) {
                    await model.digest(thread, now: now) ?? Assistant.fallbackDigest(thread, now: now)
                }.value
                guard !Task.isCancelled else { return }
                assistantDigests[thread.key] = digest
                await cache.save(digest, for: thread, account: account)
            }
        }
    }

    /// Opens an entry's email (in its account's Inbox).
    func openAssistantEntry(_ key: String) {
        guard let account = sidebarScope else { return }
        select(.account(email: account, labelId: "INBOX"))
        openFromList(key)
    }

    /// A question about the mail: the matching emails (from everything cached for the account), and, with the model,
    /// a short answer drawn from them.
    func askAssistant(_ question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        assistantAskTask?.cancel()
        assistantQuestion = trimmed
        guard !trimmed.isEmpty, let account = sidebarScope else {
            assistantAnswer = nil; assistantResults = []; assistantAsking = false
            return
        }
        let all = (try? modelContextForAssistant.fetch(FetchDescriptor<MailThread>(
            predicate: #Predicate { $0.accountEmail == account }, sortBy: [SortDescriptor(\.lastDate, order: .reverse)]))) ?? []
        let threads = all.filter { !$0.labelTokens.contains(",SPAM,") && !$0.labelTokens.contains(",TRASH,") }.map { thread in
            Assistant.Thread(key: thread.key, historyId: thread.historyId, sender: Self.assistantSender(thread.participants),
                             subject: thread.subject, snippet: thread.snippet, date: thread.lastDate,
                             lastFromMe: thread.lastFromMe, isUnread: thread.isUnread)
        }
        let results = Assistant.search(trimmed, in: threads)
        assistantResults = results
        assistantAnswer = nil
        guard assistantModel.isAvailable, !results.isEmpty else { return }
        let model = assistantModel
        assistantAsking = true
        assistantAskTask = Task {
            let answer = await Task.detached(priority: .userInitiated) { await model.answer(trimmed, from: results, now: Date()) }.value
            guard !Task.isCancelled else { return }
            assistantAnswer = answer
            assistantAsking = false
        }
    }

    func clearAssistantQuestion() {
        assistantAskTask?.cancel()
        assistantQuestion = ""
        assistantAnswer = nil
        assistantResults = []
        assistantAsking = false
    }
}
