import Foundation

/// Local search over cached threads. Words must all match (subject, participants or snippet, ignoring case
/// and accents). A few Gmail operators work locally too: from:, subject:, is:unread, is:read, is:starred.
/// Other operators (has:attachment, before:, …) are left to Gmail's search on Enter.
struct SearchMatcher {
    private let words: [String]
    private let from: [String]
    private let subject: [String]
    private let unread: Bool?
    private let starred: Bool

    init(_ query: String) {
        var words: [String] = [], from: [String] = [], subject: [String] = []
        var unread: Bool?, starred = false
        for token in query.split(whereSeparator: \.isWhitespace).map(String.init) {
            let lower = SearchMatcher.fold(token)
            if lower.hasPrefix("from:") { from.append(String(lower.dropFirst(5))) }
            else if lower.hasPrefix("subject:") { subject.append(String(lower.dropFirst(8))) }
            else if lower == "is:unread" { unread = true }
            else if lower == "is:read" { unread = false }
            else if lower == "is:starred" { starred = true }
            else if lower.contains(":") { continue }
            else { words.append(lower) }
        }
        self.words = words
        self.from = from
        self.subject = subject
        self.unread = unread
        self.starred = starred
    }

    func matches(subject threadSubject: String, participants: String, snippet: String, isUnread: Bool, isStarred: Bool) -> Bool {
        matches(Folded(subject: threadSubject, participants: participants, snippet: snippet), isUnread: isUnread, isStarred: isStarred)
    }

    /// Faster path: fields already folded (lowercased, accents removed), e.g. from `SearchIndex`.
    func matches(_ fields: Folded, isUnread: Bool, isStarred: Bool) -> Bool {
        if let unread, unread != isUnread { return false }
        if starred && !isStarred { return false }
        guard from.allSatisfy({ fields.participants.contains($0) }) else { return false }
        guard subject.allSatisfy({ fields.subject.contains($0) }) else { return false }
        return words.allSatisfy { fields.subject.contains($0) || fields.participants.contains($0) || fields.snippet.contains($0) }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    struct Folded {
        let subject: String
        let participants: String
        let snippet: String
        init(subject: String, participants: String, snippet: String) {
            self.subject = SearchMatcher.fold(subject)
            self.participants = SearchMatcher.fold(participants)
            self.snippet = SearchMatcher.fold(snippet)
        }
    }
}

/// Plain, pre-folded copies of the searchable fields of a list of threads. Reading SwiftData properties is the
/// expensive part of searching, so this is built once and reused for every keystroke until the store changes.
@MainActor
final class SearchSnapshot {
    struct Entry {
        let key: String
        let fields: SearchMatcher.Folded
        let isUnread: Bool
        let isStarred: Bool
        let isSpam: Bool
    }

    private var entries: [Entry] = []
    private var builtCount = -1
    private var builtVersion = -1

    /// Indices into `threads` that match. Rebuilds the snapshot only if the list or the store changed.
    func matches(_ threads: [MailThread], dataVersion: Int, matcher: SearchMatcher, remote: Set<String>) -> [Int] {
        if builtCount != threads.count || builtVersion != dataVersion {
            let spam = MailThread.token("SPAM")
            entries = threads.map { thread in
                Entry(key: thread.key,
                      fields: SearchMatcher.Folded(subject: thread.subject, participants: thread.participants, snippet: thread.snippet),
                      isUnread: thread.isUnread, isStarred: thread.isStarred, isSpam: thread.labelTokens.contains(spam))
            }
            builtCount = threads.count
            builtVersion = dataVersion
        }
        var result: [Int] = []
        for (index, entry) in entries.enumerated() where !entry.isSpam {
            if remote.contains(entry.key) || matcher.matches(entry.fields, isUnread: entry.isUnread, isStarred: entry.isStarred) {
                result.append(index)
            }
        }
        return result
    }
}
