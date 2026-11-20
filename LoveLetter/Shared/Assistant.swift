import CryptoKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The Assistant page: a day planner drawn from the Inbox, laid out like an old book's contents. Everything is
/// worked out on this Mac (Apple's on-device model when it's there, plain rules otherwise); nothing is sent anywhere
/// and no email text is logged.
enum Assistant {
    /// A thread as the Assistant sees it (plain values, so the work can run off the main thread).
    struct Thread: Sendable, Equatable {
        let key: String
        let historyId: String
        /// The first person in the thread who isn't me ("Antonella Russo"), or the sender's name.
        let sender: String
        let subject: String
        let snippet: String
        let date: Date
        let lastFromMe: Bool
        let isUnread: Bool
    }

    enum Kind: String, Codable, Sendable, CaseIterable {
        case needsReply, fromPerson, update, receipt

        var title: String {
            switch self {
            case .needsReply: "Needs a reply"
            case .fromPerson: "From people"
            case .update: "Updates"
            case .receipt: "Receipts and notices"
            }
        }
    }

    /// Something dated an email mentions: a meeting, call, deadline, delivery, event or promised follow-up.
    struct DatedItem: Codable, Sendable, Equatable {
        var phrase: String
        /// The day it happens.
        var day: Date
        /// The time of day, if one was given.
        var hasTime: Bool
    }

    /// What the Assistant keeps per thread: its contents phrase, its kind, and its dated items.
    struct Digest: Codable, Sendable, Equatable {
        var phrase: String
        var kind: Kind
        var items: [DatedItem]
        /// Made by the model (or by the plain rules, when it isn't available).
        var byModel: Bool
    }

    // MARK: Windows

    /// TODAY covers the last 24 hours of the Inbox (or since midnight, if that's longer: it never is).
    static let todayWindow: TimeInterval = 24 * 60 * 60
    /// Dated items are looked for in mail from the last two weeks, and shown up to two weeks ahead.
    static let lookBackDays = 14
    static let lookAheadDays = 14
    /// At most this many threads are digested at once (newest first).
    static let digestLimit = 80

    // MARK: The page

    struct Entry: Equatable, Identifiable, Sendable {
        let key: String
        let phrase: String
        var id: String { key + phrase }
    }

    struct Chapter: Equatable, Identifiable, Sendable {
        let kind: Kind
        let entries: [Entry]
        var id: String { kind.rawValue }
    }

    struct Line: Equatable, Identifiable, Sendable {
        let key: String
        let phrase: String
        let when: Date
        let hasTime: Bool
        var id: String { key + phrase + "\(when.timeIntervalSince1970)" }
    }

    struct Page: Equatable, Sendable {
        var today: [Chapter] = []
        /// Dated items happening today (with leaders to their time).
        var todayItems: [Line] = []
        var tomorrow: [Line] = []
        var upcoming: [Line] = []
        var isEmpty: Bool { today.isEmpty && todayItems.isEmpty && tomorrow.isEmpty && upcoming.isEmpty }
    }

    /// Lays the page out from the threads and what's known about them. Threads without a digest yet don't show
    /// (they appear as they're worked out).
    static func page(threads: [Thread], digests: [String: Digest], now: Date = Date(), calendar: Calendar = .current) -> Page {
        var page = Page()
        let since = now.addingTimeInterval(-todayWindow)
        let recent = threads.filter { $0.date >= since }.sorted { $0.date > $1.date }
        for kind in Kind.allCases {
            let entries = recent.compactMap { thread -> Entry? in
                guard let digest = digests[thread.key], digest.kind == kind else { return nil }
                if kind == .needsReply && thread.lastFromMe { return nil }   // already answered
                return Entry(key: thread.key, phrase: digest.phrase)
            }
            if !entries.isEmpty { page.today.append(Chapter(kind: kind, entries: entries)) }
        }
        let startOfToday = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday),
              let dayAfter = calendar.date(byAdding: .day, value: 2, to: startOfToday),
              let horizon = calendar.date(byAdding: .day, value: lookAheadDays + 1, to: startOfToday) else { return page }
        var seen = Set<String>()
        for thread in threads {
            for item in digests[thread.key]?.items ?? [] {
                let line = Line(key: thread.key, phrase: item.phrase, when: item.day, hasTime: item.hasTime)
                // The same thing mentioned in several emails shows once.
                let dedupe = item.phrase.lowercased() + "|\(calendar.startOfDay(for: item.day).timeIntervalSince1970)"
                guard seen.insert(dedupe).inserted else { continue }
                if item.day >= startOfToday && item.day < tomorrow { page.todayItems.append(line) }
                else if item.day >= tomorrow && item.day < dayAfter { page.tomorrow.append(line) }
                else if item.day >= dayAfter && item.day < horizon { page.upcoming.append(line) }
            }
        }
        page.todayItems.sort { $0.when < $1.when }
        page.tomorrow.sort { $0.when < $1.when }
        page.upcoming.sort { $0.when < $1.when }
        return page
    }

    // MARK: Plain rules (no model)

    /// "Antonella — website feedback, second round": the sender's first name, then the subject's first words.
    static func fallbackPhrase(_ thread: Thread) -> String {
        let name = firstName(thread.sender)
        let words = cleanSubject(thread.subject).split(separator: " ").prefix(6).joined(separator: " ")
        if words.isEmpty { return name }
        return name.isEmpty ? words : "\(name) \u{2014} \(words)"
    }

    static func firstName(_ sender: String) -> String {
        let trimmed = sender.trimmingCharacters(in: .whitespaces)
        // Companies keep their name ("Juniper Books"); people go by their first name.
        if trimmed.split(separator: " ").count > 2 || companyWords.contains(where: { trimmed.lowercased().contains($0) }) {
            return trimmed
        }
        return trimmed.split(separator: " ").first.map(String.init) ?? trimmed
    }

    private static let companyWords = ["inc", "llc", "ltd", "team", "books", "bank", "studio", "support", "billing",
                                       "notification", "rewards", "transit", "supply", "news", "digest", "store", "shop"]

    static func cleanSubject(_ subject: String) -> String {
        subject.replacingOccurrences(of: "^((re|fwd?|fw)\\s*:\\s*)+", with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
    }

    static func fallbackKind(_ thread: Thread) -> Kind {
        let text = (thread.subject + " " + thread.snippet).lowercased()
        if ["receipt", "invoice", "order", "payment", "shipped", "delivered", "confirmation", "statement", "security alert",
            "verify", "password", "subscription", "renewal", "your trip"].contains(where: text.contains) { return .receipt }
        if ["newsletter", "digest", "weekly", "issue ", "unsubscribe", "sale", "% off", "new post", "update:"].contains(where: text.contains) {
            return .update
        }
        if thread.snippet.contains("?") || ["can you", "could you", "let me know", "please", "would you", "are you free"]
            .contains(where: text.contains) { return .needsReply }
        return .fromPerson
    }

    /// Dates the system's detector finds in the subject and preview (when the model isn't available): days from
    /// today to the look-ahead horizon only.
    static func fallbackItems(_ thread: Thread, phrase: String, now: Date = Date(), calendar: Calendar = .current) -> [DatedItem] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let text = thread.subject + ". " + thread.snippet
        let start = calendar.startOfDay(for: now)
        guard let horizon = calendar.date(byAdding: .day, value: lookAheadDays + 1, to: start) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let date = match.date, date >= start, date < horizon else { return nil }
            let hasTime = match.timeZone != nil || text[Range(match.range, in: text)!].contains(":")
                || text[Range(match.range, in: text)!].lowercased().contains("am") || text[Range(match.range, in: text)!].lowercased().contains("pm")
            return DatedItem(phrase: phrase, day: date, hasTime: hasTime)
        }.prefix(2).map { $0 }
    }

    static func fallbackDigest(_ thread: Thread, now: Date = Date()) -> Digest {
        let phrase = fallbackPhrase(thread)
        return Digest(phrase: phrase, kind: fallbackKind(thread), items: fallbackItems(thread, phrase: phrase, now: now), byModel: false)
    }

    // MARK: Search

    private static let stopWords: Set<String> = ["what", "did", "does", "do", "say", "said", "about", "the", "a", "an", "and",
                                                 "or", "of", "to", "in", "on", "for", "from", "with", "is", "was", "are",
                                                 "were", "when", "where", "who", "how", "why", "which", "me", "my", "i",
                                                 "it", "that", "this", "any", "anything", "there", "be", "has", "have", "tell"]

    /// The question's meaningful words (lowercased, accents off).
    static func keywords(_ question: String) -> [String] {
        SearchMatcher.fold(question).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { $0.count > 1 && !stopWords.contains($0) }
    }

    /// Threads ranked by how many of the question's words they contain (sender words count double), newest first
    /// among equals.
    static func search(_ question: String, in threads: [Thread], limit: Int = 8) -> [Thread] {
        let words = keywords(question)
        guard !words.isEmpty else { return [] }
        let scored = threads.compactMap { thread -> (Thread, Int)? in
            let sender = SearchMatcher.fold(thread.sender)
            let text = SearchMatcher.fold(thread.subject + " " + thread.snippet)
            let score = words.reduce(0) { $0 + (sender.contains($1) ? 2 : 0) + (text.contains($1) ? 1 : 0) }
            return score > 0 ? (thread, score) : nil
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.date > $1.0.date }.prefix(limit).map(\.0)
    }
}

// MARK: - The model

/// Works out a thread's digest, and answers questions over a few threads. Apple's on-device model; tests use a fake.
protocol AssistantModel: Sendable {
    var isAvailable: Bool { get }
    func digest(_ thread: Assistant.Thread, now: Date) async -> Assistant.Digest?
    func answer(_ question: String, from threads: [Assistant.Thread], now: Date) async -> String?
}

struct AppleAssistantModel: AssistantModel {
    var isAvailable: Bool { PitchClassifier.modelAvailable }

    static let snippetLimit = 600

    static func describe(_ thread: Assistant.Thread) -> String {
        "From: \(thread.sender)\nSent: \(thread.date.formatted(date: .complete, time: .shortened))\nSubject: \(thread.subject)\n\n"
            + String(thread.snippet.prefix(snippetLimit))
    }

    func digest(_ thread: Assistant.Thread, now: Date) async -> Assistant.Digest? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            let instructions = """
            You read one email and write a line for a reader's daily contents page. Today is \
            \(now.formatted(date: .complete, time: .omitted)). Be brief and factual; never invent anything.
            """
            let session = LanguageModelSession(instructions: instructions)
            guard let response = try? await session.respond(to: Self.describe(thread), generating: ModelDigest.self) else { return nil }
            let digest = response.content
            let calendar = Calendar.current
            let phrase = Self.clean(digest.phrase) ?? Assistant.fallbackPhrase(thread)
            let items: [Assistant.DatedItem] = digest.items.compactMap { item in
                guard item.confident, let day = Self.parse(day: item.date, time: item.time, calendar: calendar) else { return nil }
                let start = calendar.startOfDay(for: now)
                guard day >= start, day < start.addingTimeInterval(Double(Assistant.lookAheadDays + 1) * 86_400) else { return nil }
                return Assistant.DatedItem(phrase: Self.clean(item.phrase) ?? phrase, day: day, hasTime: !item.time.isEmpty)
            }
            return Assistant.Digest(phrase: phrase, kind: Assistant.Kind(rawValue: digest.kind) ?? Assistant.fallbackKind(thread),
                                    items: Array(items.prefix(3)), byModel: true)
        }
        #endif
        return nil
    }

    func answer(_ question: String, from threads: [Assistant.Thread], now: Date) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable, !threads.isEmpty {
            let instructions = """
            You answer a question about the reader's email using only the emails given. Answer in two or three short \
            sentences. If the emails don't say, say so plainly. Today is \(now.formatted(date: .complete, time: .omitted)).
            """
            let session = LanguageModelSession(instructions: instructions)
            let prompt = threads.prefix(6).map(Self.describe).joined(separator: "\n\n---\n\n") + "\n\nQuestion: \(question)"
            return try? await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #endif
        return nil
    }

    /// A phrase between 2 and 10 words, without quotes; nil if the model wrote something else.
    static func clean(_ phrase: String) -> String? {
        let text = phrase.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”.").union(.whitespacesAndNewlines))
            .replacingOccurrences(of: " - ", with: " \u{2014} ")
        let words = text.split(separator: " ").count
        return (2...10).contains(words) ? text : nil
    }

    /// "2026-11-24" and "14:00" (or "") into a date.
    static func parse(day: String, time: String, calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        let clock = time.split(separator: ":").compactMap { Int($0) }
        if clock.count >= 2, (0..<24).contains(clock[0]), (0..<60).contains(clock[1]) {
            components.hour = clock[0]; components.minute = clock[1]
        }
        return calendar.date(from: components)
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct ModelDigest {
    @Guide(description: "3 to 8 words: the sender's first name (or the company), an em dash, then what it's about. Example: 'Antonella — website feedback delayed by emergency'")
    var phrase: String
    @Guide(description: "needsReply if the sender asks the reader something or waits on them; fromPerson for other mail written by a person; update for newsletters and automated updates; receipt for receipts, orders, bills, shipping and account notices",
           .anyOf(["needsReply", "fromPerson", "update", "receipt"]))
    var kind: String
    @Guide(description: "Dated things the email mentions that happen on or after today: meetings, calls, deadlines, deliveries, events, tickets, promised follow-ups. Empty if none.")
    var items: [ModelDatedItem]
}

@available(macOS 26.0, *)
@Generable
struct ModelDatedItem {
    @Guide(description: "3 to 8 words: who or what, an em dash, the thing. Example: 'Sam — call about the lease'")
    var phrase: String
    @Guide(description: "The day it happens, as YYYY-MM-DD, worked out from the email's date for words like tomorrow or Friday")
    var date: String
    @Guide(description: "The time as HH:MM in 24-hour time, or empty if none is given")
    var time: String
    @Guide(description: "True only if the email clearly states this day")
    var confident: Bool
}
#endif

// MARK: - Cache

/// Digests kept on this Mac per account (Application Support), keyed by thread and its history id, so the page is
/// instant on reopen and a changed thread is worked out again.
actor AssistantCache {
    static let shared = AssistantCache()

    private struct Stored: Codable { var historyId: String; var digest: Assistant.Digest }
    private var byAccount: [String: [String: Stored]] = [:]
    private let directory: URL?

    init(directory: URL? = AssistantCache.defaultDirectory) { self.directory = directory }

    static var defaultDirectory: URL? {
        guard !LaunchMode.current.inMemory,
              let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("Assistant", isDirectory: true)
    }

    private func file(_ account: String) -> URL? {
        let digest = SHA256.hash(data: Data(account.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent(String(digest.prefix(24)) + ".json")
    }

    private func load(_ account: String) -> [String: Stored] {
        if let cached = byAccount[account] { return cached }
        var stored: [String: Stored] = [:]
        if let url = file(account), let data = try? Data(contentsOf: url) {
            stored = (try? JSONDecoder().decode([String: Stored].self, from: data)) ?? [:]
        }
        byAccount[account] = stored
        return stored
    }

    /// Digests still current for these threads.
    func digests(for threads: [Assistant.Thread], account: String) -> [String: Assistant.Digest] {
        let stored = load(account)
        var result: [String: Assistant.Digest] = [:]
        for thread in threads { if let entry = stored[thread.key], entry.historyId == thread.historyId { result[thread.key] = entry.digest } }
        return result
    }

    func save(_ digest: Assistant.Digest, for thread: Assistant.Thread, account: String) {
        var stored = load(account)
        stored[thread.key] = Stored(historyId: thread.historyId, digest: digest)
        byAccount[account] = stored
        guard let directory, let url = file(account), let data = try? JSONEncoder().encode(stored) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    func remove(account: String) {
        byAccount[account] = nil
        if let url = file(account) { try? FileManager.default.removeItem(at: url) }
    }
}
