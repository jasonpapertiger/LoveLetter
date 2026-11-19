import SwiftData
import SwiftUI

private struct ListScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct ThreadListView: View {
    fileprivate static let scrollSpace = "threadListScroll"
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Query private var cached: [MailThread]
    private let search: String?
    private let limit: Int
    private let labelId: String
    private let onReachEnd: () -> Void

    /// A mailbox, newest first, `limit` at a time (scrolling to the end asks for more); or, when `search` is
    /// non-empty, every cached thread matching it.
    init(mailbox: Mailbox, search: String? = nil, limit: Int = .max, onReachEnd: @escaping () -> Void = {}) {
        self.search = search
        self.limit = limit
        self.labelId = mailbox.labelId
        self.onReachEnd = onReachEnd
        // Pitches is a view of the Inbox (sorted on this Mac).
        let token = MailThread.token(mailbox.labelId == LabelCatalog.pitches ? "INBOX" : mailbox.labelId)
        var descriptor: FetchDescriptor<MailThread>
        if search != nil {
            descriptor = FetchDescriptor(sortBy: [SortDescriptor(\.lastDate, order: .reverse)])
        } else if mailbox.labelId == LabelCatalog.archive {
            // Archive: out of the Inbox, not in Trash or Spam, not a local draft or scheduled card.
            let inbox = MailThread.token("INBOX"), trash = MailThread.token("TRASH"), spam = MailThread.token("SPAM")
            let draft = MailThread.token("DRAFT"), scheduled = MailThread.token(ScheduleBook.label)
            let email = mailbox.accountEmail ?? ""
            let anyAccount = mailbox.accountEmail == nil
            descriptor = FetchDescriptor(predicate: #Predicate<MailThread> {
                (anyAccount || $0.accountEmail == email) && !$0.labelTokens.contains(inbox)
                    && !$0.labelTokens.contains(trash) && !$0.labelTokens.contains(spam)
                    && !$0.labelTokens.contains(draft) && !$0.labelTokens.contains(scheduled)
            }, sortBy: [SortDescriptor(\.lastDate, order: .reverse)])
        } else if let email = mailbox.accountEmail {
            descriptor = FetchDescriptor(predicate: #Predicate<MailThread> { $0.accountEmail == email && $0.labelTokens.contains(token) },
                                         sortBy: [SortDescriptor(\.lastDate, order: .reverse)])
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate<MailThread> { $0.labelTokens.contains(token) },
                                         sortBy: [SortDescriptor(\.lastDate, order: .reverse)])
        }
        if search == nil, limit < .max { descriptor.fetchLimit = limit }
        _cached = Query(descriptor)
    }

    /// The cards shown: the mailbox, or search matches (local, plus Gmail's results after Enter).
    private var threads: [MailThread] {
        let hidden = model.hiddenAccounts
        let cached = hidden.isEmpty ? self.cached : self.cached.filter { !hidden.contains($0.accountEmail) }
        guard let search else {
            switch labelId {
            case "INBOX" where model.sortsPitches: return cached.filter { !model.isPitch($0.key) }
            case LabelCatalog.pitches: return cached.filter { model.isPitch($0.key) }
            default: return cached
            }
        }
        let all = cached
        return searchSnapshot.matches(all, dataVersion: model.dataVersion, matcher: SearchMatcher(search),
                                      remote: model.remoteSearchKeys).map { all[$0] }
    }

    /// Reused across keystrokes (a plain cache object, not observed state).
    @State private var searchSnapshot = SearchSnapshot()

    @State private var swipe = SwipeController()

    var body: some View {
        // Filtered once per update (search runs over every cached thread).
        let threads = self.threads
        // List layout: flat rows with faint rules between them; side by side: cards.
        let flat = model.layout == .list
        let firstKey = threads.first?.key
        // List layout: quiet date groups (Yesterday, Earlier this week, August…) before each group's first row.
        let headings = flat ? DateGroups.headings(threads, key: \.key, date: \.lastDate) : [:]
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(spacing: flat ? 0 : Theme.cardGap) {
                ForEach(threads, id: \.key) { thread in
                    if let heading = headings[thread.key] {
                        DateGroupHeading(text: heading, first: thread.key == firstKey)
                            #if DEBUG
                            .modifier(LayoutProbe.FrameLogger(name: thread.key == firstKey ? "heading-first" : "heading-\(heading)"))
                            #endif
                    }
                    ThreadRow(thread: thread,
                              isSelected: model.selectedThreadKey == thread.key,
                              swipe: swipe, flat: flat) {
                        withAnimation(Motion.flow(reduceMotion)) { model.openFromList(thread.key) }
                    }
                    .overlay(alignment: .top) {
                        if flat, thread.key != firstKey, headings[thread.key] == nil {
                            MessageRule().padding(.horizontal, Theme.flatRowInset)
                        }
                    }
                    .transition(swipe.transition(for: thread.key, reduceMotion: reduceMotion))
                    #if DEBUG
                    .modifier(LayoutProbe.FrameLogger(name: thread.key == firstKey ? "card-first" : "card-\(thread.key)"))
                    #endif
                }
                if labelId == "TRASH", !threads.isEmpty {
                    Text(Theme.trashNote).font(Theme.caption).foregroundStyle(palette.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.top, Space.lx)
                }
                if search == nil, cached.count >= limit {
                    // Reaching the end of what's loaded loads the next page.
                    Color.clear.frame(height: 1).onAppear(perform: onReachEnd)
                }
            }
            // How far the list has scrolled (the List heading's fade shows only once rows pass under it), read from
            // the stack's top without taking a row (so no card gap opens above the first card).
            .background(alignment: .top) {
                GeometryReader { geometry in
                    Color.clear.preference(key: ListScrollOffsetKey.self,
                                           value: geometry.frame(in: .named(Self.scrollSpace)).minY)
                }
                .frame(height: 0)
            }
            .padding(.horizontal, flat ? Theme.flatListInset : Theme.cardInset)
            // List layout: the first row starts below the heading's fade, so nothing on it is faded.
            // The first card or row starts on the shared content line (the header band's end).
            .padding(.top, Space.none)
            .padding(.bottom, Theme.columnBottomInset)
            // Rows animate in and out for archive/delete/sync; search results just swap.
            .animation(search == nil ? Motion.flow(reduceMotion) : nil, value: Self.signature(threads))
        }
        .scrollIndicators(.never)
        .coordinateSpace(name: Self.scrollSpace)
        .onPreferenceChange(ListScrollOffsetKey.self) { offset in
            // At rest the list's top sits on the content line (offset 0); any scroll moves it up.
            model.reportListScrolled(offset < -1)
        }
        // Keyboard selection (j/k) keeps the selected card in view.
        .onChange(of: model.selectedThreadKey) { _, key in
            guard let key, threads.contains(where: { $0.key == key }) else { return }
            withAnimation(Motion.gentle(reduceMotion)) { proxy.scrollTo(key) }
        }
        }
        .background(palette.bg)
        .overlay {
            if threads.isEmpty {
                Group {
                    if model.isSyncing {
                        Text("Loading\u{2026}").font(Theme.body)
                    } else {
                        VStack(spacing: Space.ms) {
                            Text(Theme.emptyListText).font(Theme.emptyListFont)
                            if labelId == "TRASH" { Text(Theme.trashNote).font(Theme.caption) }
                        }
                    }
                }
                .foregroundStyle(palette.muted)
                .transition(.opacity)
            }
        }
        .animation(Motion.gentle(reduceMotion), value: threads.isEmpty)
        .background(ListKeyMonitor { handleKey($0) })
        .background(SwipeScrollMonitor(controller: swipe) { key, edge in commitSwipe(key, edge) })
        // Archive / delete from the reading pane's icons slide the card out like e / #.
        .onChange(of: model.triageRequest) { _, request in
            guard let request, threads.contains(where: { $0.key == request.threadKey }) else { return }
            model.takeTriageRequest(request)
            commitSwipe(request.threadKey, request.kind == .delete ? .leading : .trailing,
                        kind: request.kind, block: request.block)
        }
        .onAppear { swipe.reduceMotion = reduceMotion }
        .onChange(of: threads.count, initial: true) { _, count in model.reportListCount(count) }
        .onDisappear { swipe.onCommit = nil }
    }

    /// A cheap identity for the list's contents (count + hash of the keys, no array copy) to animate on.
    private static func signature(_ threads: [MailThread]) -> Int {
        var hasher = Hasher()
        hasher.combine(threads.count)
        for thread in threads { hasher.combine(thread.key) }
        return hasher.finalize()
    }

    // MARK: Keys

    /// j/k/↓/↑ move, Enter/o open, e archive, # delete, s star, u unread, c compose, / search, ? keys, ⌘Z undo.
    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        let keys = threads.map(\.key)
        // After Esc closed an email, j/k and Return carry on from it.
        let current = (model.selectedThreadKey ?? model.lastClosedKey).flatMap { keys.firstIndex(of: $0) }
        // E / # / S / U act on the card under the pointer, else the open one.
        let target = TriageTarget.resolve(hovered: swipe.effectiveHoveredKey, selected: model.selectedThreadKey, in: keys)
        if model.spamMenu != nil { return false }
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f":
                withAnimation(Motion.flow(reduceMotion)) { model.openSearch() }
                return true
            case "z" where model.pendingTriage != nil:
                withAnimation(Motion.flow(reduceMotion)) { model.undoTriage() }
                return true
            default:
                return false
            }
        }
        guard flags.isEmpty, model.openPanel == nil || event.characters == "?" else { return false }
        switch (event.keyCode, event.characters ?? "") {
        case (125, _), (_, "j"):
            guard !keys.isEmpty else { return true }
            swipe.suspendHover()
            let next = min((current ?? -1) + 1, keys.count - 1)
            if next == keys.count - 1, search == nil, cached.count >= limit { onReachEnd() }
            model.showThread(keys[next])
            if model.layout == .list, !model.showsListReader { model.cueListRow(keys[next]) }
        case (126, _), (_, "k"):
            guard !keys.isEmpty else { return true }
            swipe.suspendHover()
            let previous = keys[max((current ?? keys.count) - 1, 0)]
            model.showThread(previous)
            if model.layout == .list, !model.showsListReader { model.cueListRow(previous) }
        case (36, _), (76, _), (_, "o"):
            // Stacked list: Return opens the selected card over the list.
            if model.layout == .list, !model.showsListReader, let key = model.selectedThreadKey ?? keys.first {
                withAnimation(Motion.flow(reduceMotion)) { model.openFromList(key) }
                return true
            }
            // With a thread open, Return belongs to the conversation (expand/collapse the focused message).
            guard model.selectedThreadKey == nil, let first = keys.first else { return false }
            withAnimation(Motion.gentle(reduceMotion)) { model.showThread(current.map { keys[$0] } ?? first) }
        case (_, "e"):
            guard let target else { return true }
            commitSwipe(target, .trailing)
        case (_, "#"):
            guard let target else { return true }
            commitSwipe(target, .leading)
        case (_, "s"):
            guard let target else { return true }
            withAnimation(Motion.gentle(reduceMotion)) { model.toggleStar(target) }
        case (_, "u"):
            guard let target else { return true }
            withAnimation(Motion.gentle(reduceMotion)) { model.toggleUnread(target) }
        case (48, _) where model.showsInboxTabs:
            // Tab / ⇧Tab: Inbox ⇄ Pitches.
            withAnimation(Motion.flow(reduceMotion)) {
                model.switchInboxTab(to: event.modifierFlags.contains(.shift) ? "INBOX" : LabelCatalog.pitches)
            }
        case (_, "P") where model.sortsPitches:
            // ⇧P: Move to Pitches / Not a pitch (the sender is remembered).
            guard let target else { return true }
            swipe.slideOut(target, .trailing) {
                withAnimation(Motion.flow(reduceMotion)) { model.togglePitch(target) }
            }
        case (_, "c"):
            withAnimation(Motion.flow(reduceMotion)) { model.startNewMessage() }
        case (_, "/"):
            withAnimation(Motion.flow(reduceMotion)) { model.openSearch() }
        case (_, "?"):
            withAnimation(Motion.flow(reduceMotion)) { model.showKeyLegend() }
        default:
            return false
        }
        return true
    }

    /// Slides the card out (archive to the right, delete to the left), then archives/deletes it.
    /// Mark Spam slides out like archive (`kind` .spam, with the sender to block, if any).
    private func commitSwipe(_ key: String, _ edge: HorizontalEdge, kind requested: AppModel.TriageKind? = nil,
                             block: String? = nil) {
        let kind: AppModel.TriageKind = requested ?? (edge == .trailing ? .archive : .delete)
        // In Trash, # asks before deleting for good: the card stays while it asks.
        if model.triageAction(kind, for: key) == .deleteForever {
            swipe.springBack(key)
            withAnimation(Motion.flow(reduceMotion)) { model.triage(kind, key, next: nil) }
            return
        }
        let keys = threads.map(\.key)
        let index = keys.firstIndex(of: key)
        let next = index.flatMap { i in i + 1 < keys.count ? keys[i + 1] : (i > 0 ? keys[i - 1] : nil) }
        swipe.slideOut(key, edge) {
            withAnimation(Motion.flow(reduceMotion)) {
                model.triage(kind, key, next: next, block: block)
            }
        }
    }
}

/// "Archived · Undo" / "Deleted · Undo" during the undo window, or a short note. Muted, at the bottom of the list.
struct ListToast: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let pending = model.pendingTriage {
                HStack(spacing: Space.sm) {
                    Text(pending.action.pastTense).foregroundStyle(palette.muted)
                    Text("\u{00B7}").foregroundStyle(palette.muted)
                    Button("Undo") { withAnimation(Motion.flow(reduceMotion)) { model.undoTriage() } }
                        .buttonStyle(QuietTextButtonStyle(emphasized: true))
                }
                .id("triage-\(pending.threadKey)")
            } else if model.pendingSend != nil {
                // New message, reply or draft: "Message sent · Undo ×" for the undo window (× sends it now).
                HStack(spacing: Space.sm) {
                    Text("Message sent").foregroundStyle(palette.fg)
                    Text("\u{00B7}").foregroundStyle(palette.muted)
                    Button("Undo") { withAnimation(Motion.flow(reduceMotion)) { model.undoSend() } }
                        .buttonStyle(QuietTextButtonStyle(emphasized: true))
                    Button { withAnimation(Motion.flow(reduceMotion)) { model.sendNowFromToast() } } label: {
                        Image(systemName: "xmark").font(.system(size: Glyph.mini, weight: .semibold))
                    }
                    .buttonStyle(QuietTextButtonStyle())
                    .padding(.leading, Space.xs)
                    .help("Send now")
                    .accessibilityLabel("Send now")
                }
            } else if let error = model.lastError {
                HStack(spacing: Space.sm) {
                    Text(error).foregroundStyle(palette.muted)
                    if model.lastErrorRetry {
                        Text("\u{00B7}").foregroundStyle(palette.muted)
                        Button("Retry") { model.lastError = nil; Task { await model.refresh() } }
                            .buttonStyle(QuietTextButtonStyle(emphasized: true))
                    }
                }
            } else if let move = model.pitchMove {
                HStack(spacing: Space.sm) {
                    Text(move.toPitches ? "Moved to Pitches" : "Back in the Inbox").foregroundStyle(palette.muted)
                    Text("\u{00B7}").foregroundStyle(palette.muted)
                    Button("Undo") { withAnimation(Motion.flow(reduceMotion)) { model.undoPitchMove() } }
                        .buttonStyle(QuietTextButtonStyle(emphasized: true))
                }
                .id("pitch-\(move.id)")
            } else if let note = model.listNote {
                Text(note).foregroundStyle(palette.muted)
            }
        }
        .font(Theme.undoLineFont)
        .padding(.horizontal, Space.ml)
        .frame(height: Theme.toastHeight)
        .background(Capsule().fill(palette.cardSelected))
        .opacity(isEmpty ? 0 : 1)
        .offset(y: isEmpty ? Motion.toastRise : 0)
        .animation(Motion.flow(reduceMotion), value: model.pendingTriage)
        .animation(Motion.flow(reduceMotion), value: model.lastError)
        .animation(Motion.flow(reduceMotion), value: model.listNote)
        .animation(Motion.flow(reduceMotion), value: model.pendingSend)
        .animation(Motion.flow(reduceMotion), value: model.pitchMove)
        .allowsHitTesting(!isEmpty && (model.listNote == nil || model.lastError != nil))
    }

    private var isEmpty: Bool {
        model.pendingTriage == nil && model.listNote == nil && model.pendingSend == nil && model.lastError == nil
            && model.pitchMove == nil
    }

}

struct ThreadRow: View {
    @Environment(\.palette) private var palette
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let thread: MailThread
    let isSelected: Bool
    let swipe: SwipeController
    var flat = false
    let action: () -> Void
    @State private var hovering = false
    /// Hovered, or the email the Mark Spam menu is about (the pointer is over the menu by then).
    /// All accounts: the account pill shows, with a little more room at the row's left.
    private var marks: Bool { model.showsAccountMarks }
    private var cardInset: CGFloat { Theme.cardContentInset + (marks ? Theme.accountPillRoom(flat: false) : 0) }
    private var flatInset: CGFloat { Theme.flatRowInset + (marks ? Theme.accountPillRoom(flat: true) : 0) }

    private var lit: Bool { hovering || model.spamMenu?.threadKey == thread.key }

    var body: some View {
        let offset = swipe.offset(for: thread.key)
        Group { if flat { row } else { card } }
            .offset(x: offset)
            .background(SwipeBackdrop(offset: offset, threshold: swipe.threshold, labels: thread.labelIds))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                // Every row measures the same width; writing an unchanged value would re-render them all.
                if swipe.width != width { swipe.width = width }
            }
            .onHover { inside in
                hovering = inside
                swipe.hover(thread.key, inside)
                model.reportListHover(thread.key, inside)
                // The pointer takes over from the keyboard's (or the return) highlight.
                if inside, flat, model.listCueKey != nil { model.cueListRow(nil) }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { swipe.drag(thread.key, translation: $0.translation) }
                    .onEnded { swipe.dragEnded(thread.key, predicted: $0.predictedEndTranslation.width) }
            )
            .accessibilityAction(named: "Archive") { swipe.onCommit?(thread.key, .trailing) }
            .accessibilityAction(named: "Delete") { swipe.onCommit?(thread.key, .leading) }
            .contextMenu { menu }
    }

    /// Right-click: this email's actions, with their keys.
    @ViewBuilder private var menu: some View {
        let key = thread.key
        if model.sortsPitches, thread.labelIds.contains("INBOX") {
            Button(model.isPitch(key) ? "Not a Pitch" : "Move to Pitches") { movePitch() }
                .keyboardShortcut("p", modifiers: .shift)
            Divider()
        }
        Button(AppModel.TriageAction.title(.archive, labels: thread.labelIds)) { model.requestTriage(.archive, key) }
            .keyboardShortcut("e", modifiers: [])
        Button(AppModel.TriageAction.title(.delete, labels: thread.labelIds)) { model.requestTriage(.delete, key) }
            .keyboardShortcut("#", modifiers: [])
        Divider()
        Button(thread.isStarred ? "Unstar" : "Star") {
            withAnimation(Motion.gentle(reduceMotion)) { model.toggleStar(key) }
        }
        .keyboardShortcut("s", modifiers: [])
        Button(thread.isUnread ? "Mark as Read" : "Mark as Unread") {
            withAnimation(Motion.gentle(reduceMotion)) { model.toggleUnread(key) }
        }
        .keyboardShortcut("u", modifiers: [])
        Button("Mark Spam\u{2026}") { withAnimation(Motion.flow(reduceMotion)) { model.openSpamMenu(for: key) } }
            .keyboardShortcut("!", modifiers: .command)
    }

    /// Inbox ⇄ Pitches: the card slides out like an archive, then it's filed (the sender is remembered).
    private func movePitch() {
        let key = thread.key
        swipe.slideOut(key, .trailing) {
            withAnimation(Motion.flow(reduceMotion)) { model.togglePitch(key) }
        }
    }

    /// List layout: one line — sender, subject — snippet, marks, date — no card; hover and selection a soft fill.
    private var row: some View {
        Group {
            HStack(alignment: .firstTextBaseline, spacing: Space.ml) {
                HStack(alignment: .firstTextBaseline, spacing: Space.none) {
                    if model.showsAvatars {
                        SenderAvatar(name: avatarName).padding(.trailing, Theme.avatarGap)
                    }
                    Text(thread.participants.isEmpty ? " " : thread.participants)
                        .font(Theme.listSender)
                        .foregroundStyle(palette.fg.opacity(isSelected ? 1 : Tone.sender))
                        .lineLimit(1)
                    if thread.messageCount > 1 {
                        ThreadCount(count: thread.messageCount)
                    }
                }
                // The avatar adds to the sender column, so names keep their full width.
                .frame(width: Theme.flatSenderWidth + (model.showsAvatars ? Theme.avatarSize + Theme.avatarGap : 0),
                       alignment: .leading)
                // New mail: a dot centred between the row's left edge and the avatar's, on the avatar's
                // middle, in the account's colour (in the row's own padding: nothing moves when it goes).
                .overlay(alignment: .leading) {
                    UnreadDot(unread: thread.isUnread, account: thread.accountEmail)
                        .offset(x: Theme.unreadDotOffset(contentInset: flatInset, pill: marks))
                }
                (Text(thread.subject)
                    .font(Theme.listSubject(unread: thread.isUnread))
                    .foregroundColor(palette.fg)
                 + Text("  \u{2014}  " + thread.snippet)
                    .font(Theme.caption)
                    .foregroundColor(palette.muted.opacity(Tone.preview)))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if thread.hasDraft || thread.labelTokens.contains(",DRAFT,") {
                    Text("Draft").font(Theme.caption).foregroundStyle(palette.alert.opacity(Tone.marker))
                }
                if thread.lastFromMe {
                    Image(systemName: "arrowshape.turn.up.left").font(.system(size: Glyph.small)).foregroundStyle(palette.muted)
                        .accessibilityLabel("You replied")
                }
                // Star and date in fixed columns, so every row's marks line up.
                // The star sits just before the date (one small gap), on its line.
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    StarToggle(threadKey: thread.key, starred: thread.isStarred, rowHovered: hovering)
                        .frame(width: Theme.listStarColumn)
                    Text(MailDateText.short(thread.lastDate))
                        .font(Theme.caption.monospacedDigit())
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .background(alignment: .leading) {
                AccountPill(account: thread.accountEmail)
                    .offset(x: Theme.accountPillInset - flatInset)
            }
            .padding(.leading, flatInset)
            .padding(.trailing, Theme.flatRowInset)
            .frame(height: Theme.flatRowHeight)
            .animation(Motion.gentle(reduceMotion), value: thread.isUnread)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.flatRowHoverRadius, style: .continuous)
                    .fill(lit || model.listCueKey == thread.key
                          ? palette.card.opacity(Theme.flatRowHoverOpacity) : palette.bg.opacity(Tone.invisibleHitArea))
                    .padding(.horizontal, Theme.flatRowHoverInset)
            )
            // Comes on quickly, fades out slowly.
            .animation(model.listCueKey == thread.key ? Motion.hover : Motion.listCueFade,
                       value: model.listCueKey == thread.key)
            // All accounts: the row reaches into the list's margin by the pill's room, so its text stays put.
            .padding(.leading, marks ? -Theme.accountPillRoom(flat: true) : 0)   // design: grows into the list margin
            .animation(Motion.gentle(reduceMotion), value: marks)
            .animation(Motion.hover, value: hovering)
            .animation(Motion.gentle(reduceMotion), value: isSelected)
            .contentShape(Rectangle())
        }
        // A tap, not a Button: the star inside is its own button and must not open the thread.
        .contentShape(Rectangle())
        .onTapGesture { if !swipe.isSwiping(thread.key) { action() } }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }

    /// Whose initials the avatar shows.
    private var avatarName: String { SenderAvatar.threadName(thread.participants, account: thread.accountEmail) }

    private var card: some View {
        Group {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    if model.showsAvatars {
                        SenderAvatar(name: avatarName, size: Theme.cardAvatarSize).padding(.trailing, Theme.cardAvatarTrailing)
                    }
                    Text(thread.participants.isEmpty ? " " : thread.participants)
                        .font(Theme.listSender)
                        .foregroundStyle(palette.fg.opacity(isSelected ? 1 : Tone.sender))
                        .lineLimit(1)
                    if thread.messageCount > 1 {
                        ThreadCount(count: thread.messageCount)
                    }
                    Spacer(minLength: 8)
                    if thread.hasDraft || thread.labelTokens.contains(",DRAFT,") {
                        Text("Draft")
                            .font(Theme.caption)
                            .foregroundStyle(palette.alert.opacity(Tone.marker))
                            .transition(.opacity)
                    }
                    if thread.lastFromMe {
                        Image(systemName: "arrowshape.turn.up.left")
                            .font(.system(size: Glyph.small))
                            .foregroundStyle(palette.muted)
                            .help("You replied")
                            .accessibilityLabel("You replied")
                    }
                    // The star sits just before the date (one small gap), on its line.
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        StarToggle(threadKey: thread.key, starred: thread.isStarred, rowHovered: hovering)
                            .frame(width: Theme.listStarColumn)
                        Text(MailDateText.short(thread.lastDate))
                            .font(Theme.caption.monospacedDigit())
                            .foregroundStyle(palette.muted)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                // New mail: a dot centred between the card's left edge and the avatar's, on the avatar's
                // middle, in the account's colour (in the card's own padding: nothing moves when it goes).
                .overlay(alignment: .leading) {
                    UnreadDot(unread: thread.isUnread, account: thread.accountEmail)
                        .offset(x: Theme.unreadDotOffset(contentInset: cardInset, pill: marks))
                }
                Text(thread.subject)
                    .font(Theme.listSubject(unread: thread.isUnread))
                    .foregroundStyle(palette.fg)
                    .lineLimit(1)
                    .padding(.bottom, Theme.listSubjectBottomSpacing)
                Text(thread.snippet)
                    .font(Theme.caption)
                    .foregroundStyle(isSelected ? palette.fgSoft : palette.muted.opacity(Tone.preview))
                    .lineLimit(1)
            }
            .background(alignment: .leading) {
                AccountPill(account: thread.accountEmail)
                    .offset(x: Theme.accountPillInset - cardInset)
            }
            .padding(.leading, cardInset)
            .padding(.trailing, Theme.cardContentInset)
            .animation(Motion.gentle(reduceMotion), value: marks)
            .padding(.vertical, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(isSelected: isSelected, isHovered: lit, restingFill: palette.card.opacity(Theme.cardRestOpacity),
                         cornerRadius: Theme.cardRadius, palette: palette)
            .animation(Motion.hover, value: hovering)
            .animation(Motion.gentle(reduceMotion), value: isSelected)
            .animation(Motion.gentle(reduceMotion), value: thread.isUnread)
            .animation(Motion.gentle(reduceMotion), value: thread.hasDraft)
            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        // A tap, not a Button: the star inside is its own button and must not open the thread.
        .contentShape(Rectangle())
        .onTapGesture { if !swipe.isSwiping(thread.key) { action() } }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

/// What shows behind a card while it's being swiped: "Archive" on the left as it moves right, "Delete" on the
/// right as it moves left, on a slightly deeper warm fill. The label firms up once the swipe would commit.
struct SwipeBackdrop: View {
    let offset: CGFloat
    let threshold: CGFloat
    /// The thread's labels: in Archive a right swipe moves to Inbox; in Trash it restores, and left deletes forever.
    var labels: [String] = ["INBOX"]
    @Environment(\.palette) private var palette

    var body: some View {
        let archiving = offset > 0
        let committed = abs(offset) >= threshold
        let action = AppModel.TriageAction.resolve(archiving ? .archive : .delete, labels: labels)
        HStack(spacing: Space.sm) {
            if !archiving { Spacer(minLength: 0) }
            Image(systemName: action.symbol).font(.system(size: Glyph.regular))
            Text(AppModel.TriageAction.title(archiving ? .archive : .delete, labels: labels)).font(TypeScale.ui)
            if archiving { Spacer(minLength: 0) }
        }
        .foregroundStyle(committed ? (archiving ? palette.fg : palette.alert) : palette.muted)
        .padding(.horizontal, Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(palette.hover))
        .opacity(min(1, abs(offset) / 40))
        .animation(Motion.hover, value: committed)
    }
}

/// The star beside a thread's date: filled honey when starred; an outline only while the row is hovered otherwise.
/// Clicking it stars or unstars (it doesn't open the thread), with a small pop.
struct StarToggle: View {
    let threadKey: String
    let starred: Bool
    let rowHovered: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var pop = false

    var body: some View {
        Button {
            withAnimation(Motion.gentle(reduceMotion)) { model.toggleStar(threadKey) }
            guard !reduceMotion else { return }
            pop = true
            withAnimation(Motion.flow(reduceMotion).delay(0.12)) { pop = false }
        } label: {
            Image(systemName: starred ? "star.fill" : "star")
                .font(.system(size: Theme.listStarSize))
                .foregroundStyle(starred ? palette.star : (hovering ? palette.fg : palette.muted))
                .scaleEffect(pop ? Theme.starPopScale : 1)
                .frame(width: Theme.listStarHitWidth, height: Theme.listStarHitHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .opacity(starred || rowHovered ? 1 : 0)
        .allowsHitTesting(starred || rowHovered)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: rowHovered)
        .animation(Motion.hover, value: hovering)
        .animation(Motion.flow(reduceMotion), value: pop)
        .help(starred ? "Unstar (S)" : "Star (S)")
        .accessibilityLabel(starred ? "Unstar" : "Star")
    }
}

/// List layout: the mailbox's name in the subject serif (a little smaller), a faded count beside it, on the same
/// line an opened email's subject uses, pinned above the rows with a soft fade under it.
struct MailboxHeading: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query private var labels: [MailLabel]

    /// Inbox: how many are unread (as in the sidebar); other mailboxes: how many conversations are listed.
    private var headingCount: Int {
        guard !model.isSearchActive else { return model.listCount }
        let account = model.selection?.accountEmail
        switch model.selection?.labelId {
        case "INBOX": return model.inboxUnreadShown(labels, account: account)
        case LabelCatalog.pitches: return model.unreadPitches(account: account)
        default: return model.listCount
        }
    }

    var body: some View {
        let flat = model.layout == .list
        // One size in both layouts (the card view's), whatever the text size; only its baseline follows the subject.
        let size = Theme.inboxTabsCardSize
        HStack(alignment: .firstTextBaseline, spacing: Theme.headingCountGap) {
            if model.showsInboxTabs {
                InboxTabs(size: size)
            } else {
            Text(model.mailboxTitle)
                .font(Theme.bodySerif(size: size, weight: Theme.readingSubjectWeight))
                .foregroundStyle(palette.fg)
                .lineLimit(1)
                #if DEBUG
                .modifier(LayoutProbe.BaselineLogger(name: "baseline-heading"))
                #endif
            }
            if !model.showsInboxTabs, headingCount > 0 {
                Text("\(headingCount)")
                    .font(Theme.caption.monospacedDigit())
                    .foregroundStyle(palette.muted.opacity(Theme.headingCountOpacity))
                    .contentTransition(.numericText())
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            if model.emptiableFolderOpen != nil, model.listCount > 0 { EmptyTrashButton().transition(.opacity) }
        }
        // On the shared header baseline (the subject's, the picker's); the rows start where the band ends.
        .padding(.leading, flat ? Theme.flatListInset + Theme.flatRowInset : Theme.tabsLineInset)
        .padding(.trailing, flat ? Theme.flatListInset : Theme.trashLineInset)
        .headerBand(bodySize: model.reader.bodySize)
        .background(palette.bg)
        .overlay(alignment: .bottom) {
            // Only once rows have scrolled under the heading; never over the first row at rest.
            LinearGradient(colors: [palette.bg, palette.bg.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: Theme.subjectHeaderFade)
                .offset(y: Theme.subjectHeaderFade)
                .opacity(model.listScrolled ? 1 : 0)
                .animation(Motion.hover, value: model.listScrolled)
                .allowsHitTesting(false)
        }
        .zIndex(1)
        .animation(Motion.gentle(reduceMotion), value: headingCount)
        .animation(Motion.gentle(reduceMotion), value: model.mailboxTitle)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Trash confirmations

/// "Empty Trash" / "Empty Spam": a quiet text action, pinned at the top of that list.
struct EmptyTrashButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let label = model.emptiableFolderOpen ?? "TRASH"
        let name = label == "SPAM" ? "Spam" : "Trash"
        Button("Empty \(name)") { withAnimation(Motion.flow(reduceMotion)) { model.requestEmpty(label) } }
            .buttonStyle(QuietTextButtonStyle())
            .disabled(model.emptyTrashRequest != nil || model.emptyTrashProgress != nil || model.emptyTrashFinished)
            .help("Permanently delete everything in \(name)")
    }
}

/// The question (or progress) for deleting for good, as a centred popup like Settings: the question in the
/// reading serif, the warning muted below it, then Delete (warm red) and Cancel on the right. Esc cancels.
struct TrashConfirmCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Stage: Equatable {
        case confirmEmpty(Int), deleting(Int, Int), emptied, confirmForever
    }

    private var stage: Stage? {
        if let total = model.emptyTrashRequest { return .confirmEmpty(total) }
        if let progress = model.emptyTrashProgress { return .deleting(progress.done, progress.total) }
        if model.emptyTrashFinished { return .emptied }
        if model.deleteForeverRequest != nil { return .confirmForever }
        return nil
    }

    var body: some View {
        Group {
            if let stage { content(stage) }
        }
        .padding(.horizontal, Space.xxl)
        .padding(.vertical, Space.xl)
        .frame(width: Theme.popupWidth, alignment: .leading)
        .animation(Motion.flow(reduceMotion), value: stage)
    }

    @ViewBuilder private func content(_ stage: Stage) -> some View {
        let serif = Theme.bodySerif(size: model.reader.bodySize)
        switch stage {
        case .confirmEmpty(let total):
            question("Permanently delete \(total.formatted()) email\(total == 1 ? "" : "s")?",
                     confirm: model.confirmEmptyTrash, cancel: model.cancelEmptyTrash)
        case .confirmForever:
            question("Delete this conversation forever?",
                     confirm: model.confirmDeleteForever, cancel: model.cancelDeleteForever)
        case .deleting(let done, let total):
            Text("Deleting \(done.formatted()) of \(total.formatted())\u{2026}")
                .font(serif).foregroundStyle(palette.fg)
                .contentTransition(.numericText())
                .animation(Motion.gentle(reduceMotion), value: done)
        case .emptied:
            Text("\(model.emptyingFolderName) is empty").font(serif).foregroundStyle(palette.fg)
        }
    }

    private func question(_ title: String, confirm: @escaping () -> Void, cancel: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(Theme.bodySerif(size: model.reader.bodySize))
                .foregroundStyle(palette.fg)
                .fixedSize(horizontal: false, vertical: true)
            Text("This can\u{2019}t be undone.")
                .font(Theme.caption)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.l) {
                Spacer(minLength: 0)
                Button("Delete") { withAnimation(Motion.flow(reduceMotion)) { confirm() } }
                    .buttonStyle(QuietTextButtonStyle(tint: palette.alert))
                Button("Cancel") { withAnimation(Motion.flow(reduceMotion)) { cancel() } }
                    .buttonStyle(QuietTextButtonStyle())
            }
            .padding(.top, Space.s)
        }
    }
}

// MARK: - Mark Spam

/// ⌘!: Mark Spam, or Mark Spam and block the sender or their domain. A centred popup like Settings.
/// ↑/↓ move, Return chooses, Esc (or a click on the backdrop) closes.
struct SpamMenuCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let menu = model.spamMenu {
            VStack(alignment: .leading, spacing: Space.xxs) {
                ForEach(Array(menu.choices.enumerated()), id: \.offset) { index, choice in
                    row(choice, highlighted: index == menu.highlighted)
                        .onHover { if $0 { model.highlightSpamRow(index) } }
                        .onTapGesture { withAnimation(Motion.flow(reduceMotion)) { model.chooseSpam(choice) } }
                        .transition(Motion.insertion(reduceMotion))
                }
            }
            .padding(Space.s)
            .frame(width: Theme.popupWidth)
            .animation(Motion.gentle(reduceMotion), value: menu.choices)
            .animation(Motion.hover, value: menu.highlighted)
            .background(ListKeyMonitor(exclusive: false) { handleKey($0) })
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Mark Spam")
        }
    }

    private func row(_ choice: AppModel.SpamMenu.Choice, highlighted: Bool) -> some View {
        HStack(spacing: Space.ms) {
            Group {
                switch choice {
                case .spam: ChromeIcon(systemName: "nosign")
                case .blockSender, .blockDomain: BlockedEnvelopeIcon()
                }
            }
            .foregroundStyle(highlighted ? palette.fg : palette.muted)
            .frame(width: Width.menuIcon)
            Text(title(choice))
                .font(TypeScale.ui)
                .foregroundStyle(palette.fg)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.ms)
        .frame(height: Control.rowHeight)
        .background(RoundedRectangle(cornerRadius: Radius.pill, style: .continuous).fill(highlighted ? palette.cardHover : .clear))
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isButton)
    }

    private func title(_ choice: AppModel.SpamMenu.Choice) -> String {
        switch choice {
        case .spam: "Mark Spam"
        case .blockSender(let address): "Mark Spam, and block \(address)"
        case .blockDomain(let domain): "Mark Spam, and block \(domain)"
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        // Closed, but still fading out: keys go back to the app straight away.
        guard model.spamMenu != nil else { return false }
        switch event.keyCode {
        case 125: model.moveSpamHighlight(by: 1)
        case 126: model.moveSpamHighlight(by: -1)
        case 36, 76: withAnimation(Motion.flow(reduceMotion)) { model.chooseSpam() }
        case 53: withAnimation(Motion.flow(reduceMotion)) { model.closeSpamMenu() }
        default:
            guard event.modifierFlags.contains(.command) else { return true }   // plain keys stay with the menu
            // ⌘! again closes it; other ⌘ shortcuts (⌘Q, ⌘,) still work.
            guard event.charactersIgnoringModifiers == "!" || event.keyCode == 18 else { return false }
            withAnimation(Motion.flow(reduceMotion)) { model.closeSpamMenu() }
        }
        return true
    }
}

/// An envelope with a small cross: block.
struct BlockedEnvelopeIcon: View {
    @Environment(\.palette) private var palette
    var body: some View {
        ChromeIcon(systemName: "envelope")
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: Glyph.tiny, weight: .semibold))
                    .background(Circle().fill(palette.card).padding(-Line.badgeKnockout))
                    .offset(x: Theme.badgeOutset, y: Theme.badgeOutset)
            }
    }
}

/// Mark Spam's keys: ⌘! — reported as ⌘ with "!" (⇧1 on a US keyboard), or as the 1 key with ⇧ on layouts
/// where ⇧1 isn't "!" — and Gmail's own "!" without ⌘.
enum SpamShortcut {
    static func matches(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard !flags.contains(.control), !flags.contains(.option) else { return false }
        return event.charactersIgnoringModifiers == "!" || (event.keyCode == 18 && flags == [.command, .shift])
    }
}

/// One window-wide handler for Mark Spam, whatever has focus (list, email, web view): the row under the pointer,
/// else the open or selected email.
struct SpamKeyMonitor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ListKeyMonitor(exclusive: false) { event in
            guard model.spamMenu == nil, model.composer == nil || event.modifierFlags.contains(.command),
                  SpamShortcut.matches(event), let key = model.spamTarget else { return false }
            withAnimation(Motion.flow(reduceMotion)) { model.openSpamMenu(for: key) }
            return true
        }
    }
}

/// "Inbox 9   Pitches 3": the open tab at full strength with its count small and muted after it; the other dimmed.
/// Same baseline, no underline or pill. Clicking (or Tab / ⇧Tab) switches.
struct InboxTabs: View {
    let size: Double
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var labels: [MailLabel]

    var body: some View {
        let account = model.selection?.accountEmail
        let pitches = model.unreadPitches(account: account)
        let inbox = model.inboxUnreadShown(labels, account: account)
        HStack(alignment: .firstTextBaseline, spacing: Theme.inboxTabGap) {
            tab("Inbox", id: "INBOX", count: inbox)
            tab("Pitches", id: LabelCatalog.pitches, count: pitches)
        }
        .animation(Motion.gentle(reduceMotion), value: model.selection)
    }

    private func tab(_ title: String, id: String, count: Int) -> some View {
        let active = model.selection?.labelId == id
        return Button {
            withAnimation(Motion.flow(reduceMotion)) { model.switchInboxTab(to: id) }
        } label: {
            // The open tab at full size; the other a step smaller (both grow and shrink as you switch).
            TabLabel(title: title, count: count, size: size, scale: active ? 1 : Theme.inactiveTabScale)
            .opacity(active ? 1 : Theme.inactiveTabOpacity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(id == "INBOX" ? "Inbox (\u{21E7}Tab)" : "Cold pitches, sorted on this Mac (Tab)")
        .accessibilityAddTraits(active ? [.isSelected, .isHeader] : [])
        .animation(Motion.gentle(reduceMotion), value: count)
    }
}

/// A tab's name and count at a size that animates (the font size itself, so the row reflows smoothly).
struct TabLabel: View, Animatable {
    let title: String
    let count: Int
    let size: Double
    var scale: Double
    @Environment(\.palette) private var palette

    var animatableData: Double {
        get { scale }
        set { scale = newValue }
    }

    var body: some View {
        // Quarter-point steps keep the font cache small while it animates.
        let titleSize = (size * scale * 4).rounded() / 4
        HStack(alignment: .firstTextBaseline, spacing: Theme.headingCountGap * scale) {
            Text(title)
                .font(Theme.bodySerif(size: titleSize, weight: Theme.readingSubjectWeight))
                .foregroundStyle(palette.fg)
                #if DEBUG
                .modifier(LayoutProbe.BaselineLogger(name: "baseline-tab-\(title)"))
                #endif
            if count > 0 {
                Text("\(count)")
                    .font(Theme.font((12 * max(scale, 0.85) * 4).rounded() / 4).monospacedDigit())
                    .foregroundStyle(palette.muted.opacity(Theme.headingCountOpacity))
                    .contentTransition(.numericText())
            }
        }
        .fixedSize()
    }
}

/// New mail: a small dot in the account's colour. Grows in when an email is new, fades away once it's read.
struct UnreadDot: View {
    let unread: Bool
    let account: String
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        Circle()
            .fill(Theme.accountColor(model.accountColorIndex(account), dark: palette.colorScheme == .dark))
            .frame(width: Theme.unreadDotSize, height: Theme.unreadDotSize)
            .scaleEffect(unread ? 1 : Dot.collapsedScale)
            .opacity(unread ? 1 : 0)
            .accessibilityHidden(!unread)
            .accessibilityLabel("New")
            .allowsHitTesting(false)
    }
}

/// All accounts: the account's colour as a thin rounded pill at the row's left, as tall as its content. It fades
/// in and out as the view moves between All accounts and one account; the tooltip names the account.
struct AccountPill: View {
    let account: String
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        let shown = model.showsAccountMarks
        Capsule()
            .fill(Theme.accountColor(model.accountColorIndex(account), dark: palette.colorScheme == .dark))
            .frame(width: Theme.accountPillWidth)
            .opacity(shown ? 1 : 0)
            .animation(Motion.gentle(), value: shown)
            .help(shown ? model.accountTitle(account) : "")
            .accessibilityLabel(model.accountTitle(account))
            .accessibilityHidden(!shown)
    }
}

/// How many messages a conversation has, beside its sender: small, faint, tabular, set a little apart so it never
/// reads as part of the name.
struct ThreadCount: View {
    let count: Int
    @Environment(\.palette) private var palette

    var body: some View {
        Text("\(count)")
            .font(TypeScale.small.monospacedDigit())
            .foregroundStyle(palette.muted.opacity(Tone.count))
            .padding(.leading, Space.xxs)
            .accessibilityLabel("\(count) messages")
    }
}

/// A date group's name in List layout: small, muted, sentence case, on the rows' text edge. It scrolls with them.
struct DateGroupHeading: View {
    let text: String
    /// The list's first element: it sits on the content line (no space above), centred like the sidebar's first
    /// mailbox; later headings get room above, little below, so each reads as part of the rows under it.
    var first = false
    @Environment(\.palette) private var palette

    var body: some View {
        Text(text)
            .font(TypeScale.caption)
            .foregroundStyle(palette.muted)
            .frame(maxWidth: .infinity, minHeight: Control.iconBox, maxHeight: Control.iconBox, alignment: .leading)
            .padding(.horizontal, Theme.flatRowInset)
            .padding(.top, first ? Space.none : Space.l)
            .accessibilityAddTraits(.isHeader)
            .transition(.opacity)
    }
}
