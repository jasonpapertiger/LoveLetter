import CryptoKit
import Foundation

/// Someone you've written to or heard from, for suggesting recipients. Kept per account, on this Mac only.
struct Person: Codable, Sendable, Hashable {
    var email: String
    var name: String
    /// Messages you sent them (To or Cc), and messages from them.
    var sent = 0
    var received = 0
    var lastSent: Date?
    var lastReceived: Date?
    /// In your Google contacts or this Mac's Contacts (suggested even without mail between you).
    var isContact = false

    /// Frecency: how often and how recently, with mail you sent counting most. Each message's weight halves every
    /// `halfLife`; a contact you've never written still gets a little.
    func score(now: Date = Date()) -> Double {
        func decay(_ date: Date?) -> Double {
            guard let date else { return 0 }
            return pow(0.5, max(0, now.timeIntervalSince(date)) / PeopleRanking.halfLife)
        }
        let sentWeight = Double(sent) * PeopleRanking.sentWeight * (PeopleRanking.floor + decay(lastSent))
        let receivedWeight = Double(received) * (PeopleRanking.floor + decay(lastReceived))
        return sentWeight + receivedWeight + (isContact ? PeopleRanking.contactWeight : 0)
    }
}

enum PeopleRanking {
    static let halfLife: TimeInterval = 60 * 60 * 24 * 30
    /// Writing to someone says more than hearing from them.
    static let sentWeight = 4.0
    /// Old mail still counts a little.
    static let floor = 0.1
    static let contactWeight = 0.5
    static let suggestionLimit = 6

    /// Automated senders nobody writes back to.
    static func isAutomated(_ email: String) -> Bool {
        let local = email.split(separator: "@").first.map { $0.lowercased() } ?? ""
        let markers = ["noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "do_not_reply", "mailer-daemon",
                       "postmaster", "bounce", "notifications", "notification", "alerts", "automated", "newsletter"]
        return markers.contains { local == $0 || local.hasPrefix($0 + "-") || local.hasPrefix($0 + "+")
            || local.hasPrefix($0 + ".") || local.hasSuffix("-" + $0) || local.hasSuffix("." + $0) || local.hasSuffix("+" + $0) }
            || local.hasPrefix("noreply") || local.hasPrefix("no-reply") || local.hasPrefix("donotreply")
    }

    /// People matching what's typed, best first: the From account's people before the others, then names or
    /// addresses that start with it, then frecency. Every typed word must start a word of the name or the address.
    static func suggestions(_ query: String, people: [String: [Person]], fromAccount: String, exclude: Set<String>,
                            now: Date = Date()) -> [Person] {
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }).map(String.init)
        guard !words.isEmpty else { return [] }
        struct Candidate { var person: Person; var inFrom: Bool; var quality: Int; var score: Double }
        var best: [String: Candidate] = [:]
        for (account, list) in people {
            for person in list {
                let email = person.email.lowercased()
                guard !exclude.contains(email), let quality = match(words, person) else { continue }
                let candidate = Candidate(person: person, inFrom: account == fromAccount, quality: quality,
                                          score: person.score(now: now))
                if let existing = best[email] {
                    var merged = existing
                    merged.inFrom = existing.inFrom || candidate.inFrom
                    merged.quality = min(existing.quality, candidate.quality)
                    merged.score = max(existing.score, candidate.score)
                    if merged.person.name.isEmpty { merged.person.name = person.name }
                    best[email] = merged
                } else {
                    best[email] = candidate
                }
            }
        }
        return best.values.sorted {
            if $0.inFrom != $1.inFrom { return $0.inFrom }
            if $0.quality != $1.quality { return $0.quality < $1.quality }
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.person.email < $1.person.email
        }.prefix(suggestionLimit).map(\.person)
    }

    /// 0: the name or address starts with the first word; 1: a later word does; nil: no match.
    static func match(_ words: [String], _ person: Person) -> Int? {
        let nameWords = person.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let email = person.email.lowercased()
        let addressWords = email.split(whereSeparator: { "@._-+".contains($0) }).map(String.init)
        for word in words {
            let hit = nameWords.contains { $0.hasPrefix(word) } || addressWords.contains { $0.hasPrefix(word) }
                || email.hasPrefix(word)
            if !hit { return nil }
        }
        let first = words[0]
        return (nameWords.first?.hasPrefix(first) ?? false) || email.hasPrefix(first) ? 0 : 1
    }
}

/// Everyone in your mail headers (and, if you allow it, your contacts), per account. Built in the background as
/// mail syncs; saved in the app's Application Support folder. Never sent anywhere.
actor PeopleBook {
    static let shared = PeopleBook()

    /// account → address → person
    private var people: [String: [String: Person]] = [:]
    /// Message ids already counted, per account (re-syncing a thread doesn't count it twice).
    private var counted: [String: Set<String>] = [:]
    private var loaded: Set<String> = []
    private var saveTask: Task<Void, Never>?
    private let directory: URL?

    /// `directory` nil keeps everything in memory (tests).
    init(directory: URL? = PeopleBook.defaultDirectory) {
        self.directory = directory
    }

    static var defaultDirectory: URL? {
        guard !LaunchMode.current.inMemory,
              let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("People", isDirectory: true)
    }

    private struct Stored: Codable {
        var people: [String: Person]
        var counted: [String]
    }

    private func file(_ account: String) -> URL? {
        let digest = SHA256.hash(data: Data(account.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent(String(digest.prefix(24)) + ".json")
    }

    private func load(_ account: String) {
        guard loaded.insert(account).inserted, let url = file(account),
              let data = try? Data(contentsOf: url), let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        people[account, default: [:]].merge(stored.people) { current, _ in current }
        counted[account, default: []].formUnion(stored.counted)
    }

    /// Loads every account's saved people (at launch).
    func load(accounts: [String]) { accounts.forEach(load) }

    /// Counts the people on these messages: who you sent to (your messages' To and Cc) and who wrote to you.
    /// `me` is every address of yours (never suggested).
    func record(_ messages: [GmailMessage], account: String, me: Set<String>) {
        load(account)
        var book = people[account] ?? [:]
        var seen = counted[account] ?? []
        for message in messages where seen.insert(message.id).inserted {
            let date = message.date
            let from = EmailContact.list(message.header("From")).first
            let fromMe = from.map { me.contains($0.address.lowercased()) } ?? false
                || (message.labelIds?.contains("SENT") ?? false)
            if fromMe {
                for contact in EmailContact.list(message.header("To")) + EmailContact.list(message.header("Cc")) {
                    Self.bump(&book, contact, me: me) { person in
                        person.sent += 1
                        person.lastSent = max(person.lastSent ?? .distantPast, date)
                    }
                }
            } else if let from {
                Self.bump(&book, from, me: me) { person in
                    person.received += 1
                    person.lastReceived = max(person.lastReceived ?? .distantPast, date)
                }
            }
        }
        people[account] = book
        counted[account] = seen
        scheduleSave(account)
    }

    /// Adds people from an address book (Google contacts, this Mac's Contacts): suggested even with no mail yet.
    func addContacts(_ contacts: [EmailContact], account: String, me: Set<String>, replacing: Bool = false) {
        load(account)
        var book = people[account] ?? [:]
        if replacing { for key in book.keys { book[key]?.isContact = false } }
        for contact in contacts {
            Self.bump(&book, contact, me: me) { $0.isContact = true }
        }
        // A contact you removed and never wrote to goes.
        book = book.filter { $0.value.isContact || $0.value.sent > 0 || $0.value.received > 0 }
        people[account] = book
        scheduleSave(account)
    }

    func removeContacts(_ emails: [String], account: String) {
        load(account)
        for email in emails.map({ $0.lowercased() }) {
            guard var person = people[account]?[email] else { continue }
            person.isContact = false
            people[account]?[email] = person.sent + person.received > 0 ? person : nil
        }
        scheduleSave(account)
    }

    private static func bump(_ book: inout [String: Person], _ contact: EmailContact, me: Set<String>,
                             _ change: (inout Person) -> Void) {
        let email = contact.address.lowercased()
        guard email.contains("@"), !me.contains(email), !PeopleRanking.isAutomated(email) else { return }
        var person = book[email] ?? Person(email: email, name: "")
        // Keep the fullest name seen ("Ana Ruiz" over "ana").
        let name = contact.name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ").union(.whitespaces))
        if !name.isEmpty, name.lowercased() != email, name.count > person.name.count || person.name.isEmpty { person.name = name }
        change(&person)
        book[email] = person
    }

    /// Everyone, per account (for matching as you type).
    func snapshot() -> [String: [Person]] {
        people.mapValues { Array($0.values) }
    }

    func remove(account: String) {
        people[account] = nil
        counted[account] = nil
        loaded.remove(account)
        if let url = file(account) { try? FileManager.default.removeItem(at: url) }
    }

    private func scheduleSave(_ account: String) {
        guard directory != nil else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self.saveAll()
        }
    }

    private func saveAll() {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (account, book) in people {
            guard let url = file(account),
                  let data = try? JSONEncoder().encode(Stored(people: book, counted: Array(counted[account] ?? []))) else { continue }
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }
}
