import SwiftUI
import QuickLook
import UniformTypeIdentifiers

/// The right-hand pane: a single centered column of the open conversation, with a quiet control bar.
struct ReadingPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if let composer = model.composer, composer.isNewMessage {
                NewMessageColumn(composer: composer, bodySize: model.reader.bodySize)
                    .id(composer.id)
                    .transition(Motion.page(reduceMotion))
            } else if let thread = model.openThread {
                ReadingColumn(thread: thread, bodySize: model.reader.bodySize)
                    .id(thread.key)
                    .transition(Motion.page(reduceMotion))
            } else {
                Text("No conversation selected")
                    .font(Theme.body)
                    .foregroundStyle(palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .animation(Motion.gentle(reduceMotion), value: model.openThread?.key)
        .animation(Motion.gentle(reduceMotion), value: model.composer?.isNewMessage == true)
        .background(ListKeyMonitor(exclusive: false) { handleKey($0) })
    }

    /// r/a/f reply, n/p move between messages, Return or space open/close the focused one, ⇧E all.
    private func handleKey(_ event: NSEvent) -> Bool {
        if model.spamMenu != nil { return false }
        // Stacked list: ⌘[ goes back to the list.
        if model.showsListReader, event.modifierFlags.intersection([.command, .control, .option]) == .command,
           event.charactersIgnoringModifiers == "[" {
            withAnimation(Motion.flow(reduceMotion)) { model.backToList() }
            return true
        }
        guard model.openThread != nil, model.openPanel == nil,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch (event.keyCode, event.characters ?? "") {
        case (_, "r"), (_, "a"), (_, "f"):
            guard model.composer == nil else { return false }
            let mode: Composer.Mode = event.characters == "r" ? .reply : event.characters == "a" ? .replyAll : .forward
            withAnimation(Motion.flow(reduceMotion)) { model.startComposer(mode) }
        case (_, "n"):
            withAnimation(Motion.gentle(reduceMotion)) { model.moveConversationFocus(by: 1) }
        case (_, "p"):
            withAnimation(Motion.gentle(reduceMotion)) { model.moveConversationFocus(by: -1) }
        case (36, _), (76, _), (49, _):
            guard let id = model.focusedMessageId else { return false }
            ConversationMotion.toggle(id, model: model, reduceMotion: reduceMotion)
        case (53, _):
            // Details, then the email: back to the list, or (side by side) closed.
            return withAnimation(Motion.flow(reduceMotion)) { model.handleEscape() }
        case (_, "E"):
            Task { @MainActor in
                            await model.prepareToggleExpandAll()
                            withAnimation(Motion.reveal(reduceMotion)) { model.toggleExpandAll() }
                        }
        default:
            return false
        }
        return true
    }
}

struct ReadingColumn: View {
    let thread: OpenThread
    let bodySize: Double
    @Environment(\.readingMargin) private var readingMargin
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The top-right actions' measured width: the subject wraps before them.
    @State private var triageWidth: CGFloat = 0

    /// Centre of the subject's first line, from its top: where the line's icons centre.
    private var subjectFirstLineOffset: CGFloat {
        let size = bodySize * Theme.readingSubjectScale
        // Centred on the line box, then lifted to the capitals' centre (Source Serif sits low in its line).
        return (size * Theme.readingSubjectLineHeight - Theme.chromeIconBox) / 2 - size * Theme.subjectCapCentreLift
    }

    /// The subject stays put while the messages scroll under it: back arrow (List layout) hanging in the left
    /// margin, the subject, archive and trash at the right edge. Same page colour (the grain is window-wide), and
    /// a soft fade under it instead of a line.
    private var subjectHeader: some View {
        SelectableText(text: Theme.readingSubjectText(thread.subject, bodySize: bodySize, palette: palette),
                       highlight: palette.highlight)
            #if DEBUG
            .modifier(LayoutProbe.FrameLogger(name: "subject"))
            #endif
            // Room for the actions ("…", star, archive, trash) on the subject's first line at the column's right edge:
            // their measured width (less how far they hang past the edge), plus the usual gap.
            .padding(.trailing, showsTriage
                     ? max(Theme.subjectTriageReserve, triageWidth - Theme.triageOverhang + Theme.subjectTriageGap) : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                if showsTriage {
                    ThreadTriageButtons()
                        .fixedSize()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { triageWidth = $0 }
                        #if DEBUG
                        .modifier(LayoutProbe.FrameLogger(name: "triage"))
                        #endif
                        .offset(x: Theme.triageOverhang, y: subjectFirstLineOffset)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topLeading) {
                if model.showsListReader {
                    QuietIconButton(systemName: "chevron.left", label: "Back to list", shortcut: "Esc") {
                        withAnimation(Motion.flow(reduceMotion)) { model.backToList() }
                    }
                    .offset(x: -Theme.chromeIconBox - Theme.backArrowGap + Theme.backChevronInkInset,
                            y: subjectFirstLineOffset)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: Theme.readingColumnWidth, alignment: .leading)
            .padding(.horizontal, readingMargin)
            .padding(.top, Theme.readingTopMargin)
            .padding(.bottom, Theme.subjectHeaderBottomSpacing)
            .frame(maxWidth: .infinity)
            .background(palette.paper)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [palette.paper, palette.paper.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Theme.subjectHeaderFade)
                    .offset(y: Theme.subjectHeaderFade)
                    .allowsHitTesting(false)
            }
            .zIndex(1)
    }

    var body: some View {
        VStack(spacing: Space.none) {
        subjectHeader
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: Space.none) {
                if thread.isLoading && thread.messages.isEmpty {
                    Text("Loading…")
                        .font(Theme.body)
                        .foregroundStyle(palette.muted)
                } else if thread.messages.isEmpty {
                    Text("This conversation couldn't be loaded.")
                        .font(Theme.body)
                        .foregroundStyle(palette.muted)
                }

                ConversationMessages(thread: thread, bodySize: bodySize)

                if !thread.messages.isEmpty {
                    replyArea
                }
            }
            .frame(maxWidth: Theme.readingColumnWidth, alignment: .leading)
            .padding(.horizontal, readingMargin)
            .padding(.top, Theme.readingMessageSpacing - Theme.subjectHeaderBottomSpacing
                     + (model.showsAvatars ? Theme.readingAvatarOverhang : 0))
            // With a composer open, the scroll anchor below it supplies the bottom room instead.
            .padding(.bottom, model.composer?.threadKey == thread.key ? 0 : Theme.readingBottomMargin)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .animation(Motion.flow(reduceMotion), value: bodySize)
        .animation(Motion.gentle(reduceMotion), value: thread.messages.count)
        .onAppear { showLatest(proxy) }
        .onChange(of: thread.messages.count) { showLatest(proxy) }
        // n / p keep the focused message in view.
        .onChange(of: model.focusedMessageId) { _, id in
            guard let id else { return }
            withAnimation(Motion.gentle(reduceMotion)) { proxy.scrollTo(Theme.messageScrollAnchor(id)) }
        }
        .onChange(of: model.composer?.id) { _, id in
            guard id != nil, model.composer?.threadKey == thread.key else { return }
            // Keep the new composer in view, after its reveal has started.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                withAnimation(Motion.flow(reduceMotion)) { proxy.scrollTo(Self.composerAnchor, anchor: .bottom) }
            }
        }
        }
        }
    }

    static let composerAnchor = "composer"

    /// Archive and trash for a real thread (not a scheduled message or a new one).
    private var showsTriage: Bool {
        !thread.messages.isEmpty && model.scheduledItem(forKey: thread.key) == nil
    }

    /// Under the last message: "Sent · Undo" while a send can be undone, then the composer or the reply actions.
    @ViewBuilder
    private var replyArea: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            if let pending = model.pendingSend, pending.threadKey == thread.key {
                SentUndoLine()
                    .padding(.top, Space.lx)
                    .transition(.opacity)
            }
            if let composer = model.composer, composer.threadKey == thread.key {
                ComposerView(composer: composer, bodySize: bodySize)
                    .padding(.top, Theme.composerRuleTopSpacing)
                    #if DEBUG
                    .modifier(LayoutProbe.FrameLogger(name: "composer"))
                    #endif
                    .transition(Motion.insertion(reduceMotion))
            } else if let item = model.scheduledItem(forKey: thread.key) {
                ScheduledActions(item: item)
                    .padding(.top, Theme.replyActionsTopSpacing)
                    .transition(.opacity)
            } else {
                ReplyActions()
                    .padding(.top, Theme.replyActionsTopSpacing)
                    .transition(.opacity)
            }
            // Scrolling to this lands the composer's footer this far above the window's bottom edge.
            Color.clear.frame(height: Theme.composerScrollMargin).id(Self.composerAnchor)
        }
        .animation(Motion.gentle(reduceMotion), value: model.pendingSend)
    }

    /// A conversation opens already positioned at its newest message: no scrolling motion. Its header lands clear
    /// of the subject's fade. Earlier messages can settle their height a moment later (HTML sheets), so it's
    /// placed again briefly after, unless the conversation changed meanwhile.
    private func showLatest(_ proxy: ScrollViewProxy) {
        guard thread.messages.count > 1, let latest = thread.messages.last else { return }
        func place() {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { proxy.scrollTo(Theme.messageScrollAnchor(latest.id), anchor: .top) }
        }
        place()
        let key = thread.key, count = thread.messages.count
        for delay in [0.25, 0.7] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard model.openThread?.key == key, model.openThread?.messages.count == count,
                      model.focusedMessageId == nil || model.focusedMessageId == latest.id else { return }
                place()
            }
        }
    }
}

struct MessageView: View {
    let message: ThreadMessage
    let bodySize: Double
    var focused = false
    /// Clicking the sender line closes the message (nil for a single-message thread).
    var onHeaderClick: (() -> Void)? = nil
    @Environment(\.palette) private var palette
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    /// HTML mail: Load images / Reader view, shared by the header and the body.
    @State private var htmlState = HTMLMessageState(loadImages: false)
    @State private var htmlStateReady = false
    /// Width of the controls on the sender line's right (reserved so the name and date never run under them).
    @State private var headerControlsWidth: CGFloat = 0

    private var showsDetails: Bool { model.detailsMessageId == message.id }
    private var senderDomain: String? {
        message.fromContact?.address.split(separator: "@").last.map(String.init)
    }

    private func toggleDetails() {
        withAnimation(Motion.reveal(reduceMotion)) { model.toggleDetails(message.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            // The name and the "to …" line open the details; anywhere else on the header closes the message.
            // The avatar centres on the name's line (its baseline guide), not on the whole header.
            HStack(alignment: .firstTextBaseline, spacing: Theme.readingAvatarGap) {
            if model.showsAvatars {
                SenderAvatar(name: message.from, size: Theme.readingAvatarSize)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.ms) {
                    Button { toggleDetails() } label: {
                        Text(message.from).font(Theme.readingSender).lineLimit(1)
                    }
                    .buttonStyle(SenderNameButtonStyle())
                    .help(showsDetails ? "Hide details" : "Show addresses")
                    // n/p focus: a small dot in the margin, taking no space.
                    .overlay(alignment: .leading) {
                        Circle().fill(palette.muted).frame(width: Dot.small, height: Dot.small)
                            .offset(x: -Theme.focusDotInset - (model.showsAvatars ? Theme.readingAvatarSize + Theme.readingAvatarGap : 0))
                            .opacity(focused ? 1 : 0)
                    }
                    if message.isDraft {
                        DraftTag()
                        Text("edited " + MailDateText.reading(message.date))
                            .font(Theme.readingDate)
                            .foregroundStyle(palette.muted)
                            .lineLimit(1)
                    } else {
                        Text(MailDateText.reading(message.date))
                            .font(Theme.readingDate)
                            .foregroundStyle(palette.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                // Leave room for the controls on the right of this line (they float over it).
                .padding(.trailing, headerControlsWidth > 0 ? headerControlsWidth + Theme.messageActionTextGap : 0)
                if message.hasSeveralRecipients {
                    Button { toggleDetails() } label: {
                        Text(message.recipientsLine).font(Theme.readingDate).lineLimit(1)
                    }
                    .buttonStyle(SenderNameButtonStyle(muted: true))
                    .opacity(showsDetails ? 0 : 1)
                    .frame(height: showsDetails ? 0 : nil, alignment: .top)
                    .clipped()
                }
                Collapsible(isExpanded: showsDetails) {
                    MessageDetails(message: message).padding(.top, Space.sm)
                }
            }
            }
            .contentShape(Rectangle())
            .onTapGesture { onHeaderClick?() }
            .help(onHeaderClick == nil ? "" : "Close")
            .accessibilityAction(named: "Close") { onHeaderClick?() }
            // This message's own Reply / Forward, there when the pointer is over it (or it has n/p focus).
            // Newsletters keep a quiet "Unsubscribe" on the right of the sender line.
            .overlay(alignment: .topTrailing) {
                HStack(spacing: Theme.messageActionTextGap) {
                    MessageActions(messageId: message.id)
                        .opacity((hovering || focused) && !message.id.hasPrefix(ScheduleBook.cardPrefix) && !message.isDraft ? 1 : 0)
                        .allowsHitTesting(hovering || focused)
                        .animation(Motion.hover, value: hovering)
                    if let html = message.bodyHTML {
                        HTMLHeaderControls(html: html, bulk: message.unsubscribe != nil, state: htmlState)
                    }
                    if message.unsubscribe != nil { UnsubscribeControl(message: message) }
                }
                .frame(height: Theme.chromeControlHeight)
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerControlsWidth = $0 }
                // Centred on the left side's middle: the avatar's centre, or the name line's optical middle.
                .offset(y: Theme.messageHeaderControlsTop(avatar: model.showsAvatars))
            }
            .padding(.bottom, Theme.readingParagraphSpacing(bodySize))

            if message.isDraft, model.composer?.gmailDraftMessageId == message.id {
                Text("Editing this draft below")
                    .font(Theme.readingDate)
                    .foregroundStyle(palette.muted)
            } else if message.isDraft {
                SelectableText(text: Theme.readingBodyText(message.paragraphs, size: bodySize, palette: palette),
                               highlight: palette.highlight)
                    .opacity(Theme.draftBodyOpacity)
                DraftActions(messageId: message.id)
                    .padding(.top, Theme.readingParagraphSpacing(bodySize))
            } else if let html = message.bodyHTML {
                HTMLMessageView(html: html, bodySize: bodySize, bulk: message.unsubscribe != nil,
                                senderDomain: senderDomain, attachments: message.attachments, state: htmlState)
                    .onAppear {
                        guard !htmlStateReady else { return }
                        htmlStateReady = true
                        htmlState.loadImages = model.loadsImages(from: senderDomain)
                    }
            } else {
                SelectableText(text: Theme.readingBodyText(message.paragraphs, size: bodySize, palette: palette),
                               highlight: palette.highlight)
            }
            // Pictures the email doesn't already place show in the body; other files are chips at the end.
            let laidOut = AttachmentLayout.split(message.attachments, html: message.bodyHTML)
            if !laidOut.images.isEmpty {
                InlineImages(images: laidOut.images)
                    .padding(.top, Theme.readingParagraphSpacing(bodySize))
            }
            if !laidOut.files.isEmpty {
                ReceivedAttachments(attachments: laidOut.files)
                    .padding(.top, Theme.readingParagraphSpacing(bodySize))
            }
            if message.bodyHTML == nil, let quoted = message.quotedHistory {
                QuotedFold(text: quoted, bodySize: bodySize)
                    .padding(.top, Theme.readingParagraphSpacing(bodySize))
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
    }
}

/// "Unsubscribe" → "Unsubscribe from The Slow Reader? Unsubscribe · Cancel" → "Unsubscribing…" → "Unsubscribed".
struct UnsubscribeControl: View {
    let message: ThreadMessage
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = model.unsubscribeState(for: message)
        HStack(spacing: Space.ms) {
            switch state {
            case nil:
                Button("Unsubscribe") { change { model.askToUnsubscribe(message) } }
                    .buttonStyle(QuietTextButtonStyle())
                    .help(help)
            case .confirming:
                Text("Unsubscribe from \(message.from)?").foregroundStyle(palette.muted)
                Button("Unsubscribe") {
                    let threadKey = model.openThread?.key ?? ""
                    Task { await model.unsubscribe(message, threadKey: threadKey) }
                }
                .buttonStyle(QuietTextButtonStyle(emphasized: true))
                Button("Cancel") { change { model.cancelUnsubscribe(message) } }
                    .buttonStyle(QuietTextButtonStyle())
            case .working:
                Text("Unsubscribing\u{2026}").foregroundStyle(palette.muted)
            case .done:
                Text("Unsubscribed").foregroundStyle(palette.muted)
            case .failed:
                Text("Couldn\u{2019}t unsubscribe").foregroundStyle(palette.muted)
                Button("Try again") { change { model.askToUnsubscribe(message) } }
                    .buttonStyle(QuietTextButtonStyle())
            }
        }
        .font(TypeScale.ui)
        .lineLimit(1)
        .focusable(false)
        .transition(.opacity)
        .animation(Motion.gentle(reduceMotion), value: state)
    }

    private var help: String {
        switch message.unsubscribe?.method {
        case .oneClick: "Unsubscribe with one click"
        case .mail: "Unsubscribe by sending the list a short email"
        case .page: "Opens the sender\u{2019}s unsubscribe page"
        case nil: ""
        }
    }

    private func change(_ update: () -> Void) { withAnimation(Motion.gentle(reduceMotion)) { update() } }
}

/// From / To / Cc / Bcc / Date with full addresses, under the sender line. Addresses can be selected and copied.
struct MessageDetails: View {
    let message: ThreadMessage
    @Environment(\.palette) private var palette

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            row("From", [message.fromDetail])
            row("To", message.toDetails)
            if !message.ccContacts.isEmpty { row("Cc", message.ccContacts) }
            if !message.bccContacts.isEmpty { row("Bcc", message.bccContacts) }
            GridRow {
                label("Date")
                Text(message.date.formatted(date: .complete, time: .shortened))
                    .foregroundStyle(palette.fg)
                    .textSelection(.enabled)
            }
        }
        .font(Theme.readingDate)
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(palette.muted).gridColumnAlignment(.trailing)
    }

    private func row(_ title: String, _ contacts: [EmailContact]) -> some View {
        GridRow {
            label(title)
            contacts.enumerated().reduce(Text("")) { text, item in
                let (index, contact) = item
                var piece = text + Text(index == 0 ? "" : ", ")
                piece = piece + Text(contact.name.isEmpty ? contact.address : contact.name).foregroundColor(palette.fg)
                if !contact.address.isEmpty, !contact.name.isEmpty, contact.name != contact.address {
                    piece = piece + Text(" <\(contact.address)>").foregroundColor(palette.muted)
                }
                return piece
            }
            .foregroundStyle(palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
    }
}

/// The sender's name (or the "to …" line): plain text that darkens a little under the pointer, with a hand cursor.
struct SenderNameButtonStyle: ButtonStyle {
    var muted = false
    func makeBody(configuration: Configuration) -> some View { NameBody(configuration: configuration, muted: muted) }

    private struct NameBody: View {
        let configuration: Configuration
        let muted: Bool
        @State private var hovering = false
        @Environment(\.palette) private var palette

        var body: some View {
            configuration.label
                .foregroundStyle(muted ? (hovering ? palette.fgSoft : palette.muted)
                                       : (hovering ? palette.fg : palette.fg.opacity(Theme.senderNameRestOpacity)))
                .contentShape(Rectangle())
                .onHover { inside in
                    guard inside != hovering else { return }
                    hovering = inside
                    if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
                .onDisappear { if hovering { hovering = false; NSCursor.pop() } }
                .animation(Motion.hover, value: hovering)
        }
    }
}

/// Reply and Forward for one message in a thread (forwarding quotes just that message, with its attachments).
struct MessageActions: View {
    let messageId: String
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.messageActionSpacing) {
            action("arrowshape.turn.up.left", "Reply to this message", mode: .reply)
            action("arrowshape.turn.up.right", "Forward this message", mode: .forward)
        }
        .padding(.trailing, Theme.iconRowLeadingInset)
    }

    private func action(_ symbol: String, _ title: String, mode: Composer.Mode) -> some View {
        QuietIconButton(systemName: symbol, label: title) {
            withAnimation(Motion.flow(reduceMotion)) { model.startComposer(mode, on: messageId) }
        }
    }
}

/// Under a scheduled message: when it goes, and Edit / Cancel.
struct ScheduledActions: View {
    let item: ScheduledSend
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.composerFooterSpacing) {
            Image(systemName: "clock").font(.system(size: Theme.chromeIconSize)).foregroundStyle(palette.muted)
            Text("Sends \(SendTime.describe(item.sendAt))").foregroundStyle(palette.muted)
            Button("Edit") { withAnimation(Motion.flow(reduceMotion)) { model.editScheduled(item.id) } }
                .buttonStyle(QuietTextButtonStyle(emphasized: true))
            Button("Cancel") { withAnimation(Motion.flow(reduceMotion)) { model.cancelScheduled(item.id) } }
                .buttonStyle(QuietTextButtonStyle())
            Spacer(minLength: 0)
        }
        .font(TypeScale.ui)
    }
}

/// The reading pane's top band: "Aa" at the window margin, on the window buttons' line.
struct ReadingChrome: View {
    var body: some View {
        ChromeBar { ReaderControls() }
    }
}

/// Archive and delete for the open thread, beside "Aa". Same undo as e / # in the list.
struct ThreadTriageButtons: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var menuOpen = false

    var body: some View {
        HStack(spacing: Theme.chromeIconSpacing) {
            if let key = model.openThread?.key {
                // "…": the less common actions (Pitches, spam), in the app's own menu.
                QuietIconButton(systemName: "ellipsis", label: "More") {
                    withAnimation(Motion.flow(reduceMotion)) { menuOpen.toggle() }
                }
                .overlay(alignment: .topTrailing) {
                    if menuOpen {
                        ThreadMoreMenu(threadKey: key) { withAnimation(Motion.flow(reduceMotion)) { menuOpen = false } }
                            .fixedSize()
                            .alignmentGuide(.top) { $0[.top] - Theme.chromeIconBox - Space.xs }
                            .alignmentGuide(.trailing) { $0[.trailing] - Theme.chromeIconBox }
                            .transition(Motion.panel(reduceMotion, anchor: .topTrailing))
                    }
                }
                .zIndex(1)
                let starred = model.isStarred(key)
                Button { withAnimation(Motion.gentle(reduceMotion)) { model.toggleStar(key) } } label: {
                    ChromeIcon(systemName: starred ? "star.fill" : "star")
                }
                .buttonStyle(ChromeIconButtonStyle(tint: starred ? palette.star : nil))
                .focusable(false)
                .help(starred ? "Unstar (S)" : "Star (S)")
                .accessibilityLabel(starred ? "Unstar" : "Star")
            }
            // In Archive the first becomes Move to Inbox; in Trash, Restore and Delete forever.
            let key = model.openThread?.key ?? ""
            let archive = model.triageAction(.archive, for: key), delete = model.triageAction(.delete, for: key)
            QuietIconButton(systemName: archive.symbol,
                            label: AppModel.TriageAction.title(.archive, labels: model.openThreadLabels), shortcut: "E") {
                model.requestTriageOfOpenThread(.archive)
            }
            QuietIconButton(systemName: delete.symbol,
                            label: AppModel.TriageAction.title(.delete, labels: model.openThreadLabels), shortcut: "#") {
                model.requestTriageOfOpenThread(.delete)
            }
        }
        .onChange(of: model.openThread?.key) { menuOpen = false }
    }
}

/// The "…" menu on an open email: Not a pitch / Move to Pitches, and Mark as spam. In the popup style, each item
/// with its shortcut; Esc or a click elsewhere closes it.
struct ThreadMoreMenu: View {
    let threadKey: String
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pitch = model.isPitch(threadKey)
        VStack(alignment: .leading, spacing: Space.hair) {
            if model.sortsPitches {
                item(pitch ? "Not a pitch" : "Move to Pitches", shortcut: "\u{21E7}P") {
                    withAnimation(Motion.flow(reduceMotion)) { model.setPitch(threadKey, !pitch) }
                }
            }
            item("Mark as spam", shortcut: "\u{2318}!") { model.openSpamMenu(for: threadKey) }
        }
        .padding(Space.xs)
        .popupSurface(palette)
        .background(PanelEscapeCatcher(close: close))
        .background(ClickOutsideCatcher(close: close))
    }

    private func item(_ title: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button { close(); action() } label: {
            HStack(spacing: Space.xl) {
                Text(title).font(TypeScale.ui).foregroundStyle(palette.fg)
                Spacer(minLength: Space.none)
                Text(shortcut).font(TypeScale.caption).foregroundStyle(palette.muted)
            }
            .padding(.horizontal, Space.s)
            .frame(height: Control.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
    }
}

/// Calls `close` on a click anywhere outside this view's frame (for in-app menus).
struct ClickOutsideCatcher: NSViewRepresentable {
    let close: () -> Void

    final class Catcher: NSView {
        var close: (() -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                if !self.bounds.contains(point) { DispatchQueue.main.async { self.close?() } }
                return event
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.close = close }
}

/// A quiet "Aa" button that opens the reading settings, laid out like a Kindle quick-settings panel.
struct ReaderControls: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOpen = model.openPanel == .reader
        Button { withAnimation(Motion.flow(reduceMotion)) { model.togglePanel(.reader) } } label: {
            MorphingGlyph(isOpen: isOpen) { Text("Aa").font(Theme.chromeAaFont) }
        }
        .buttonStyle(ChromeIconButtonStyle())
        #if DEBUG
        .modifier(LayoutProbe.FrameLogger(name: "aa"))
        #endif
        .help(isOpen ? "Close reading settings" : "Reading settings")
        .accessibilityLabel(isOpen ? "Close reading settings" : "Reading settings")
    }
}

struct ReaderSettingsPanel: View {
    var body: some View {
        ReadingControls(showsPaperTexture: true)
            .padding(Space.xl)
            .frame(width: Width.column)
    }
}

/// The "Aa" panel's controls: Dark Mode, Warmth, Text size and (paper) Texture.
struct ReadingControls: View {
    var showsPaperTexture = false
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            Button { model.toggleDarkMode() } label: {
                Label("Dark Mode", systemImage: "circle.lefthalf.filled")
            }
            .buttonStyle(RoundToggleButtonStyle(isOn: model.reader.darkMode))
            .accessibilityAddTraits(model.reader.darkMode ? .isSelected : [])
            .frame(maxWidth: .infinity)
            .padding(.bottom, Space.l)

            Hairline()
                .padding(.bottom, Space.l)

            Text("Warmth")
                .font(Theme.bodyStrong)
                .foregroundStyle(palette.fg)
            ReaderSlider(value: Binding(get: { model.reader.warmth }, set: { model.setWarmth($0) }),
                         range: ReaderSettings.warmthRange, label: "Warmth")
                .padding(.top, Space.ml)
                .padding(.bottom, Space.m)

            Text("Text size")
                .font(Theme.bodyStrong)
                .foregroundStyle(palette.fg)
            ReaderSlider(value: Binding(get: { model.reader.bodySize }, set: { model.setTextSize($0) }),
                         range: ReaderSettings.bodySizeRange, label: "Text size")
                .padding(.top, Space.ml)
            if showsPaperTexture {
                Text("Texture")
                    .font(Theme.bodyStrong)
                    .foregroundStyle(palette.fg)
                    .padding(.top, Space.m)
                ReaderSlider(value: Binding(get: { model.reader.paperTexture }, set: { model.setPaperTexture($0) }),
                             range: ReaderSettings.paperTextureRange, label: "Paper texture")
                    .padding(.top, Space.ml)
            }
        }
    }
}

/// Selectable reading text (subject and message bodies): one non-editable TextKit 1 text view per block,
/// so a selection runs across paragraphs. Only one block holds a selection at a time, and the selection is
/// always drawn with the palette's highlighter, active or not, never the system blue or gray.
struct SelectableText: NSViewRepresentable {
    let text: NSAttributedString
    let highlight: Color

    /// What decides the text's layout: its characters, font and spacing (not its color).
    static func layoutKey(_ text: NSAttributedString) -> Int {
        var hasher = Hasher()
        hasher.combine(text.string)
        if text.length > 0 {
            let attributes = text.attributes(at: 0, effectiveRange: nil)
            hasher.combine((attributes[.font] as? NSFont)?.fontName)
            hasher.combine((attributes[.font] as? NSFont)?.pointSize)
            hasher.combine((attributes[.paragraphStyle] as? NSParagraphStyle)?.lineSpacing)
            hasher.combine((attributes[.paragraphStyle] as? NSParagraphStyle)?.paragraphSpacing)
            hasher.combine((attributes[.paragraphStyle] as? NSParagraphStyle)?.maximumLineHeight)
        }
        return hasher.finalize()
    }

    final class Coordinator {
        var layoutKey: Int?
        var color: NSColor?
        /// Measured heights by width for the current layout key.
        var heights: [CGFloat: CGFloat] = [:]
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ReadingTextView { ReadingTextView.make() }

    func updateNSView(_ view: ReadingTextView, context: Context) {
        let coordinator = context.coordinator
        let key = Self.layoutKey(text)
        let color = text.length > 0 ? text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil
        if coordinator.layoutKey != key {
            view.textStorage?.setAttributedString(text)
            coordinator.layoutKey = key
            coordinator.color = color
            coordinator.heights = [:]
        } else if coordinator.color != color, let storage = view.textStorage, let color {
            // Only the color changed (Warmth, Dark Mode): recolor in place, no relayout.
            storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: storage.length))
            coordinator.color = color
        }
        view.highlight = NSColor(highlight)
    }

    /// Measures on a separate, throwaway layout: SwiftUI probes several widths while sizing, and resizing the
    /// live text container for a probe would leave the visible text wrapped at the wrong width. Cached per width
    /// until the text's layout changes.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ReadingTextView, context: Context) -> CGSize? {
        // Asked for its minimum (a zero width): it can be as narrow as the window needs; it just wraps.
        if proposal.width == 0 { return CGSize(width: 0, height: 0) }
        var width = proposal.width ?? Theme.readingColumnWidth
        if !width.isFinite || width <= 0 { width = Theme.readingColumnWidth }
        let key = Self.layoutKey(text)
        if context.coordinator.layoutKey == key, let height = context.coordinator.heights[width] {
            return CGSize(width: width, height: height)
        }
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height)
        if context.coordinator.layoutKey == key { context.coordinator.heights[width] = height }
        return CGSize(width: width, height: height)
    }
}

class ReadingTextView: NSTextView {
    private static let selectionDidStart = Notification.Name("ReadingTextViewSelectionDidStart")

    /// Owned here: in a hand-built TextKit 1 stack nothing else keeps the storage alive.
    private var ownedStorage: NSTextStorage?
    private var observer: NSObjectProtocol?

    var highlight: NSColor = .yellow {
        didSet {
            guard highlight != oldValue else { return }
            (layoutManager as? HighlighterLayoutManager)?.highlight = highlight
            selectedTextAttributes = [.backgroundColor: highlight]
            needsDisplay = true
        }
    }

    static func make() -> ReadingTextView {
        let (storage, container) = makeStack()
        let view = ReadingTextView(frame: .zero, textContainer: container)
        view.setUp(storage: storage)
        return view
    }

    /// A TextKit 1 stack with the highlighter layout manager, container tracking the view's width.
    static func makeStack() -> (NSTextStorage, NSTextContainer) {
        let storage = NSTextStorage()
        let layout = HighlighterLayoutManager()
        let container = NSTextContainer(size: NSSize(width: Theme.readingColumnWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return (storage, container)
    }

    func setUp(storage: NSTextStorage) {
        ownedStorage = storage
        isEditable = false
        isSelectable = true
        isRichText = false
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        observer = NotificationCenter.default.addObserver(forName: Self.selectionDidStart, object: nil, queue: nil) {
            [weak self] note in
            guard let self, note.object as AnyObject? !== self else { return }
            MainActor.assumeIsolated { self.clearSelection() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func clearSelection() {
        guard selectedRange().length > 0 else { return }
        setSelectedRange(NSRange(location: selectedRange().location, length: 0))
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if selectedRange().length > 0 {
            NotificationCenter.default.post(name: Self.selectionDidStart, object: self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        NotificationCenter.default.post(name: Self.selectionDidStart, object: self)
        return super.becomeFirstResponder()
    }

    /// Set while focus moves to a control that acts on this selection (the composer's link field).
    var keepsSelectionOnResign = false

    override func resignFirstResponder() -> Bool {
        if !keepsSelectionOnResign { clearSelection() }
        return super.resignFirstResponder()
    }
}

/// Draws every selection highlight in the highlighter color, including the inactive/unemphasized state
/// AppKit would otherwise paint gray.
final class HighlighterLayoutManager: NSLayoutManager {
    var highlight: NSColor = .yellow

    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
                                          forCharacterRange charRange: NSRange, color: NSColor) {
        super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: highlight)
    }
}

/// A new message as a page of its own in the reading pane, in the same column as a thread.
struct NewMessageColumn: View {
    let composer: Composer
    let bodySize: Double
    @Environment(\.readingMargin) private var readingMargin

    var body: some View {
        ScrollView {
            ComposerView(composer: composer, bodySize: bodySize)
                #if DEBUG
                .modifier(LayoutProbe.FrameLogger(name: "newMessage"))
                #endif
                .frame(maxWidth: Theme.readingColumnWidth, alignment: .leading)
                .padding(.horizontal, readingMargin)
                .padding(.top, Theme.emptyReadingTopMargin)
                .padding(.bottom, Theme.readingBottomMargin)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
    }
}

/// Attachments under a received message: small muted chips (icon, name, size). Click to Quick Look;
/// hover shows "Save".
struct ReceivedAttachments: View {
    let attachments: [MessageAttachment]
    @Environment(AppModel.self) private var model
    @State private var previewURL: URL?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.attachmentChipMinWidth), spacing: Space.s, alignment: .leading)],
                  alignment: .leading, spacing: Space.s) {
            ForEach(attachments) { attachment in
                ReceivedAttachmentChip(attachment: attachment, open: { open(attachment) }, save: { save(attachment) })
            }
        }
        .quickLookPreview($previewURL)
    }

    private var threadKey: String { model.openThread?.key ?? "" }

    private func open(_ attachment: MessageAttachment) {
        Task {
            do { previewURL = try await model.attachmentFile(attachment, threadKey: threadKey) }
            catch { model.lastError = "Couldn't open \(attachment.filename): \(error.localizedDescription)" }
        }
    }

    private func save(_ attachment: MessageAttachment) {
        Task { await model.saveAttachmentToDownloads(attachment, threadKey: threadKey) }
    }
}

/// Attached pictures in the body, at reading width with soft corners (dimmed a little in Dark Mode, like an email's
/// sheet). Each is fetched when shown and kept on this Mac; a click opens Quick Look.
struct InlineImages: View {
    let images: [MessageAttachment]
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loaded: [String: (url: URL, image: NSImage)] = [:]
    @State private var previewURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(images) { attachment in
                if let item = loaded[attachment.id] {
                    Image(nsImage: item.image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        // Never larger than its own pixels; at most the reading width.
                        .frame(maxWidth: min(item.image.size.width, Theme.readingColumnWidth), alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.image, style: .continuous))
                        .brightness(palette.colorScheme == .dark ? Theme.htmlSheetDarkBrightness - 1 : 0)
                        .onTapGesture { previewURL = item.url }
                        .help(attachment.filename)
                        .accessibilityLabel(attachment.filename)
                        .accessibilityAddTraits(.isImage)
                        .transition(.opacity)
                }
            }
        }
        .animation(Motion.gentle(reduceMotion), value: loaded.count)
        .quickLookPreview($previewURL)
        .task(id: images.map(\.id)) {
            let key = model.openThread?.key ?? ""
            for attachment in images where loaded[attachment.id] == nil {
                guard let url = try? await model.attachmentFile(attachment, threadKey: key),
                      let image = NSImage(contentsOf: url) else { continue }
                loaded[attachment.id] = (url, image)
            }
        }
    }
}

struct ReceivedAttachmentChip: View {
    let attachment: MessageAttachment
    let open: () -> Void
    let save: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    private var symbol: String {
        let type = UTType(mimeType: attachment.mimeType) ?? UTType(filenameExtension: (attachment.filename as NSString).pathExtension)
        if type?.conforms(to: .image) == true { return "photo" }
        if type?.conforms(to: .pdf) == true { return "doc.richtext" }
        if type?.conforms(to: .archive) == true { return "archivebox" }
        return "doc"
    }

    var body: some View {
        HStack(spacing: Space.s) {
            Button(action: open) {
                HStack(spacing: Space.s) {
                    Image(systemName: symbol).font(.system(size: Glyph.regular))
                    Text(attachment.filename)
                        .font(TypeScale.caption)
                        .foregroundStyle(palette.fg)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(MailDateText.fileSize(attachment.size))
                        .font(TypeScale.small)
                        .foregroundStyle(palette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.muted)
            .help("Quick Look")
            Spacer(minLength: 0)
            Button("Save", action: save)
                .help("Save to Downloads")
                .buttonStyle(QuietTextButtonStyle())
                .font(TypeScale.small)
                .opacity(hovering ? 1 : 0)
                .accessibilityLabel("Save \(attachment.filename)")
        }
        .padding(.horizontal, Space.m)
        .frame(height: Control.rowHeight)
        .background(Capsule().fill(hovering ? palette.cardHover : palette.card))
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}

/// "Draft": a small warm tag beside the sender on a message saved in Gmail but not sent.
struct DraftTag: View {
    var body: some View {
        Tag(text: "Draft", tone: .warm).accessibilityLabel("Draft, not sent")
    }
}

/// Under a draft: "Edit draft · Discard". Discard asks first, in place: "Discard this draft? It can't be
/// undone. Discard · Cancel".
struct DraftActions: View {
    let messageId: String
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var asking = false

    var body: some View {
        HStack(spacing: Space.sm) {
            if asking {
                Text("Discard this draft? It can\u{2019}t be undone.").foregroundStyle(palette.muted)
                Button("Discard") { withAnimation(Motion.flow(reduceMotion)) { model.discardGmailDraft(messageId) } }
                    .buttonStyle(QuietTextButtonStyle(tint: palette.alert))
                Text("\u{00B7}").foregroundStyle(palette.muted)
                Button("Cancel") { withAnimation(Motion.gentle(reduceMotion)) { asking = false } }
                    .buttonStyle(QuietTextButtonStyle())
            } else {
                Button("Edit draft") { withAnimation(Motion.flow(reduceMotion)) { model.editDraft(messageId) } }
                    .buttonStyle(QuietTextButtonStyle(emphasized: true))
                Text("\u{00B7}").foregroundStyle(palette.muted)
                Button("Discard") { withAnimation(Motion.gentle(reduceMotion)) { asking = true } }
                    .buttonStyle(QuietTextButtonStyle())
            }
        }
        .font(TypeScale.ui)
        .transition(.opacity)
    }
}
