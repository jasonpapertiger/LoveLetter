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
            let lower = token.lowercased()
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
        func has(_ text: String, _ needle: String) -> Bool {
            needle.isEmpty || text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        if let unread, unread != isUnread { return false }
        if starred && !isStarred { return false }
        guard from.allSatisfy({ has(participants, $0) }) else { return false }
        guard subject.allSatisfy({ has(threadSubject, $0) }) else { return false }
        return words.allSatisfy { has(threadSubject, $0) || has(participants, $0) || has(snippet, $0) }
    }
}
