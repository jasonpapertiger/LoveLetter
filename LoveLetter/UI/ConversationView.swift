import AppKit
import SwiftUI

/// Opening and closing messages with the height reveal. A message that has never been open is built first
/// (closed), then revealed on the next pass, so the reveal has a height to grow to.
@MainActor
enum ConversationMotion {
    static func toggle(_ id: String, model: AppModel, reduceMotion: Bool) {
        setExpanded(id, !model.isExpanded(id), model: model, reduceMotion: reduceMotion)
    }

    static func setExpanded(_ id: String, _ expanded: Bool, model: AppModel, reduceMotion: Bool) {
        guard expanded, !model.isMaterialized(id) else {
            withAnimation(Motion.reveal(reduceMotion)) { model.setExpanded(id, expanded) }
            return
        }
        // Clean its HTML off the main thread first (a long thread's earlier messages aren't done until opened).
        Task { @MainActor in
            await model.prepareBodies([id])
            model.prepareExpansion(id)
            DispatchQueue.main.async {
                withAnimation(Motion.reveal(reduceMotion)) { model.setExpanded(id, true) }
            }
        }
    }
}

/// The open thread's messages: expanded ones in full, the rest as quiet single lines, long runs folded.
struct ConversationMessages: View {
    let thread: OpenThread
    let bodySize: Double
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let items = model.conversationItems(for: thread)
        ForEach(Array(items.enumerated()), id: \.element.rowId) { position, item in
            let gap = position == 0 ? 0 : Self.gap(after: items[position - 1], before: item)
            row(item)
                .padding(.top, gap)
                // A faint rule between a full message and its neighbours (one rule per gap, never doubled).
                .overlay(alignment: .top) {
                    if position > 0, Self.ruled(after: items[position - 1], before: item) {
                        MessageRule().offset(y: gap / 2).transition(.opacity)
                    }
                }
                .transition(Motion.insertion(reduceMotion))
        }
    }

    @ViewBuilder
    private func row(_ item: ConversationLayout.Item) -> some View {
        switch item {
        case .expanded(let index), .collapsed(let index):
            // A thread crossfading out can briefly have a layout longer than its messages.
            if thread.messages.indices.contains(index) {
                let message = thread.messages[index]
                MessageSlot(message: message, threadKey: thread.key, expanded: !item.isLine, bodySize: bodySize,
                            canCollapse: thread.messages.count > 1)
                    .id(message.id)
                    // What opening a thread and n / p scroll to: a point just above the message, so its header
                    // lands clear of the subject's fade (and the avatar's overhang) instead of under it.
                    .background(alignment: .top) {
                        Color.clear
                            .frame(height: Theme.messageScrollClearance(avatars: model.showsAvatars))
                            .alignmentGuide(.top) { $0[.bottom] }
                            .id(Theme.messageScrollAnchor(message.id))
                    }
                    #if DEBUG
                    .modifier(LayoutProbe.FrameLogger(name: "message-\(index)"))
                    #endif
            }
        case .earlier(let id, let indices):
            EarlierLine(count: indices.count) {
                withAnimation(Motion.reveal(reduceMotion)) { model.revealEarlier(id) }
            }
        }
    }

    /// Lines sit close together; full messages get room.
    static func gap(after previous: ConversationLayout.Item, before item: ConversationLayout.Item) -> CGFloat {
        if previous.isLine && item.isLine { return Theme.conversationLineGap }
        return ruled(after: previous, before: item) ? Theme.conversationRuledGap : Theme.readingMessageGap
    }

    /// Every edge of an open message gets a rule; two lines in a row don't.
    static func ruled(after previous: ConversationLayout.Item, before item: ConversationLayout.Item) -> Bool {
        !previous.isLine || !item.isLine
    }
}

extension ConversationLayout.Item {
    /// One identity per message whether it's open or a line, so opening it animates in place.
    var rowId: String {
        switch self {
        case .expanded(let index), .collapsed(let index): "m\(index)"
        case .earlier(let id, _): "earlier-\(id)"
        }
    }

    var isLine: Bool {
        if case .expanded = self { return false }
        return true
    }
}

/// One message: its single line when closed, its full view (built the first time it opens, then kept) when open.
struct MessageSlot: View {
    let message: ThreadMessage
    let threadKey: String
    /// From the layout (so a thread crossfading out keeps its own state).
    let expanded: Bool
    let bodySize: Double
    let canCollapse: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = model.conversation?.threadKey == threadKey
        let materialized = current ? model.isMaterialized(message.id) : expanded
        let focused = current && model.focusedMessageId == message.id && canCollapse
        VStack(alignment: .leading, spacing: Space.none) {
            if !expanded {
                CollapsedLine(message: message, focused: focused) { optionClick in
                    if optionClick {
                        Task { @MainActor in
                            await model.prepareToggleExpandAll()
                            withAnimation(Motion.reveal(reduceMotion)) { model.toggleExpandAll() }
                        }
                    } else {
                        ConversationMotion.setExpanded(message.id, true, model: model, reduceMotion: reduceMotion)
                    }
                }
                .transition(.opacity)
            }
            if materialized {
                Collapsible(isExpanded: expanded) {
                    MessageView(message: message, bodySize: bodySize, focused: focused,
                                onHeaderClick: canCollapse ? {
                                    ConversationMotion.setExpanded(message.id, false, model: model, reduceMotion: reduceMotion)
                                } : nil)
                        .revealRow(index: 0)
                }
            }
        }
    }
}

/// A closed message: sender · first line · date, on one quiet line. Hover (or n/p focus) lifts it slightly.
struct CollapsedLine: View {
    let message: ThreadMessage
    let focused: Bool
    /// Called with whether ⌥ was held.
    let open: (Bool) -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button { open(NSEvent.modifierFlags.contains(.option)) } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.ms) {
                Text(message.from)
                    .font(Theme.collapsedSender)
                    .foregroundStyle(palette.fg)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(message.oneLine)
                    .font(Theme.collapsedSnippet)
                    .foregroundStyle(palette.muted)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if message.isUnread {
                    Circle().fill(palette.fg).frame(width: Dot.small, height: Dot.small).alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                }
                if message.isDraft {
                    DraftTag().fixedSize()
                } else {
                    Text(MailDateText.short(message.date))
                        .font(Theme.collapsedDate)
                        .foregroundStyle(palette.muted)
                        .fixedSize()
                }
            }
            .padding(.horizontal, Theme.conversationLineInset)
            .frame(height: Theme.conversationLineHeight)
            .background(
                RoundedRectangle(cornerRadius: Radius.cardInner, style: .continuous)
                    .fill(hovering || focused ? palette.cardHover : .clear)
            )
            .padding(.horizontal, -Theme.conversationLineInset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.gentle(), value: focused)
        .help("Open (⌥-click opens all)")
        .accessibilityLabel("\(message.from), \(message.oneLine), \(MailDateText.short(message.date))")
        .accessibilityHint("Opens the message")
    }
}

/// "4 earlier messages", folded between the first and last few lines of a long run.
struct EarlierLine: View {
    let count: Int
    let reveal: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: reveal) {
            HStack(spacing: Space.s) {
                Image(systemName: "rectangle.stack").font(.system(size: Glyph.compact))
                Text("\(count) earlier messages").font(Theme.collapsedSnippet)
                Spacer(minLength: 0)
            }
            .foregroundStyle(hovering ? palette.fg : palette.muted)
            .padding(.horizontal, Theme.conversationLineInset)
            .frame(height: Theme.conversationLineHeight)
            .background(
                RoundedRectangle(cornerRadius: Radius.cardInner, style: .continuous)
                    .fill(hovering ? palette.cardHover : palette.card.opacity(Tone.hoverFill))
            )
            .padding(.horizontal, -Theme.conversationLineInset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .accessibilityLabel("Show \(count) earlier messages")
    }
}

/// The faint warm rule that sets an open message apart in a thread.
struct MessageRule: View {
    @Environment(\.palette) private var palette
    var body: some View {
        Rectangle()
            .fill(palette.line.opacity(Theme.messageRuleOpacity))
            .frame(height: Theme.hairline)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
