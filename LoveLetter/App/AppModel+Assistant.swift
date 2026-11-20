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

    /// Each engine keeps its own work (switching doesn't mix wording; switching back is instant).
    static func assistantCacheKey(_ account: String, _ engine: AssistantEngine) -> String { account + "|" + engine.rawValue }

    /// Loads the page: cached digests at once, then the rest worked out off the main thread and filled in as they
    /// arrive. With Claude: each thread's full text, in batches; if Claude can't be used, Apple stands in (with a
    /// quiet note) and the setting stays as it is.
    func loadAssistant(now: Date = Date()) {
        guard let account = sidebarScope else { return }
        let threads = assistantSourceThreads(account: account, now: now)
        let engine = assistantEngine, cache = assistantCache
        // Already working on this account with this engine (a sync, or reopening the page): let it finish rather
        // than start over; the next load picks up anything new.
        let job = Self.assistantCacheKey(account, engine)
        if assistantWorking, assistantJob == job {
            assistantThreads = threads
            return
        }
        assistantJob = job
        assistantThreads = threads
        assistantTask?.cancel()
        assistantTask = Task {
            var known = await cache.digests(for: threads, account: Self.assistantCacheKey(account, engine))
            guard !Task.isCancelled else { return }
            assistantDigests = known
            assistantNote = nil
            var missing = threads.filter { known[$0.key] == nil }
            guard !missing.isEmpty else { return }
            assistantWorking = true
            assistantProgress = (0, missing.count)
            defer { assistantWorking = false; assistantProgress = nil }
            if engine == .claude {
                missing = await digestWithClaude(missing, account: account, now: now)
                guard !Task.isCancelled, !missing.isEmpty else { return }
                // Claude couldn't do the rest: Apple stands in for those (kept under Apple's own cache).
                let apple = await cache.digests(for: missing, account: Self.assistantCacheKey(account, .apple))
                for (key, digest) in apple { assistantDigests[key] = digest }
                known = apple
                missing = missing.filter { known[$0.key] == nil }
            }
            await digestWithApple(missing, account: account, now: now)
        }
    }

    /// Threads Claude works out, a batch at a time; returns the ones it couldn't do.
    private func digestWithClaude(_ threads: [Assistant.Thread], account: String, now: Date) async -> [Assistant.Thread] {
        var remaining = threads
        let claude = claudeAssistant, cache = assistantCache
        var first = true
        while !remaining.isEmpty, !Task.isCancelled {
            // A smaller first batch, so the page starts filling in sooner.
            let batch = Array(remaining.prefix(first ? ClaudeAssistant.firstBatchSize : ClaudeAssistant.batchSize))
            first = false
            var inputs: [(thread: Assistant.Thread, text: String)] = []
            for thread in batch {
                let messages = await loadThread(thread.key, quiet: true)
                inputs.append((thread, messages.isEmpty ? thread.snippet : ClaudeAssistant.text(of: messages)))
            }
            let result = await claude.digests(inputs, now: now)
            guard !Task.isCancelled else { return remaining }
            switch result {
            case .success(let digests):
                for thread in batch {
                    guard let digest = digests[thread.key] else { continue }
                    assistantDigests[thread.key] = digest
                    await cache.save(digest, for: thread, account: Self.assistantCacheKey(account, .claude))
                }
                if let progress = assistantProgress { assistantProgress = (progress.done + batch.count, progress.total) }
                // Any thread Claude left out is worked out by Apple below.
                let skipped = batch.filter { digests[$0.key] == nil }
                remaining = Array(remaining.dropFirst(batch.count))
                if !skipped.isEmpty { return skipped + remaining }
            case .failure(let unavailable):
                assistantNote = "Claude isn\u{2019}t available (\(unavailable.reason.lowercasedFirst)). Using Apple on this Mac for now."
                return remaining
            }
        }
        return remaining
    }

    private func digestWithApple(_ threads: [Assistant.Thread], account: String, now: Date) async {
        let model = assistantModel, cache = assistantCache
        for thread in threads {
            guard !Task.isCancelled else { return }
            let digest = await Task.detached(priority: .utility) {
                await model.digest(thread, now: now) ?? Assistant.fallbackDigest(thread, now: now)
            }.value
            guard !Task.isCancelled else { return }
            assistantDigests[thread.key] = digest
            if let progress = assistantProgress { assistantProgress = (min(progress.done + 1, progress.total), progress.total) }
            await cache.save(digest, for: thread, account: Self.assistantCacheKey(account, .apple))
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
        guard !results.isEmpty else { return }
        let model = assistantModel, claude = claudeAssistant, engine = assistantEngine
        assistantAsking = true
        assistantAskTask = Task {
            defer { assistantAsking = false }
            if engine == .claude {
                var inputs: [(thread: Assistant.Thread, text: String)] = []
                for thread in results.prefix(6) {
                    let messages = await loadThread(thread.key, quiet: true)
                    inputs.append((thread, messages.isEmpty ? thread.snippet : ClaudeAssistant.text(of: messages)))
                }
                let result = await Task.detached(priority: .userInitiated) { await claude.answer(trimmed, from: inputs, now: Date()) }.value
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let answer):
                    assistantAnswer = answer
                    return
                case .failure(let unavailable):
                    assistantNote = "Claude isn\u{2019}t available (\(unavailable.reason.lowercasedFirst)). Using Apple on this Mac for now."
                }
            }
            guard model.isAvailable else { return }
            let answer = await Task.detached(priority: .userInitiated) { await model.answer(trimmed, from: results, now: Date()) }.value
            guard !Task.isCancelled else { return }
            assistantAnswer = answer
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

#if DEBUG
import OSLog
extension AppModel {
    /// `-ClaudeProbe YES`: runs Claude once with a fixed prompt (no mail) and logs whether it worked.
    func runClaudeProbeIfRequested() {
        guard UserDefaults.standard.bool(forKey: "ClaudeProbe") else { return }
        Task {
            let log = Logger(subsystem: "com.papertiger.loveletter", category: "Perf")
            log.notice("claude probe: located \(ClaudeRunner.locate() ?? "nothing", privacy: .public)")
            let start = Date()
            let result = await ClaudeRunner().run(prompt: "Reply with the single word OK.", system: "Reply briefly.", schema: nil)
            switch result {
            case .ok(let text): log.notice("claude probe: ok in \(Int(Date().timeIntervalSince(start)))s: \(String(text.prefix(40)), privacy: .public)")
            case .unavailable(let why): log.notice("claude probe: unavailable after \(Int(Date().timeIntervalSince(start)))s: \(why, privacy: .public)")
            }
        }
    }
}
#endif

extension String {
    /// "Claude took too long" → "claude took too long" (for a note mid-sentence).
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
