import Foundation

/// How a conversation is shown: which messages are open, and how runs of collapsed ones are folded.
/// Pure rules (no UI), so they can be tested.
enum ConversationLayout {
    /// A row in the reading pane.
    enum Item: Equatable {
        /// A message shown in full.
        case expanded(Int)
        /// A message shown as one line.
        case collapsed(Int)
        /// "N earlier messages": collapsed messages folded together; `id` names the group (its first message).
        case earlier(id: String, indices: [Int])
    }

    /// Collapsed runs longer than this fold their middle into one "N earlier messages" line.
    static let foldThreshold = 4
    /// Collapsed lines kept visible at the start and end of a folded run.
    static let keepBefore = 1
    static let keepAfter = 2

    /// Open by default: the newest message and any unread ones.
    static func defaultExpanded(_ messages: [(id: String, isUnread: Bool)]) -> Set<String> {
        var open = Set(messages.filter(\.isUnread).map(\.id))
        if let last = messages.last { open.insert(last.id) }
        return open
    }

    static func items(ids: [String], expanded: Set<String>, revealedGroups: Set<String>) -> [Item] {
        var items: [Item] = []
        var run: [Int] = []

        func flush() {
            defer { run = [] }
            guard !run.isEmpty else { return }
            let groupId = ids[run[keepBefore < run.count ? keepBefore : 0]]
            if run.count > foldThreshold, !revealedGroups.contains(groupId) {
                items += run.prefix(keepBefore).map { .collapsed($0) }
                items.append(.earlier(id: groupId, indices: Array(run.dropFirst(keepBefore).dropLast(keepAfter))))
                items += run.suffix(keepAfter).map { .collapsed($0) }
            } else {
                items += run.map { .collapsed($0) }
            }
        }

        for (index, id) in ids.enumerated() {
            if expanded.contains(id) {
                flush()
                items.append(.expanded(index))
            } else {
                run.append(index)
            }
        }
        flush()
        return items
    }

    /// Message indices in display order that n/p can land on (folded ones are skipped).
    static func focusable(_ items: [Item]) -> [Int] {
        items.compactMap { item in
            switch item {
            case .expanded(let index), .collapsed(let index): index
            case .earlier: nil
            }
        }
    }
}
