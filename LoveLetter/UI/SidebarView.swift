import SwiftData
import SwiftUI

struct SidebarView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Query(sort: \MailAccount.addedAt) private var accounts: [MailAccount]
    @Query private var labels: [MailLabel]

    @State private var pickerOpen = false

    private var visibleAccounts: [MailAccount] { accounts.filter { !$0.isHidden } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
        // The account picker in the shared header band (its label on the subject's baseline).
        accountHeader
            .padding(.horizontal, Space.ms)
            .headerBand(bodySize: model.reader.bodySize)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                reauthLine
                // One list of mailboxes for the chosen account (or all); it crossfades when the account changes.
                VStack(alignment: .leading, spacing: Space.hair) {
                    mailboxRows(items)
                }
                .id(model.sidebarScope ?? "")
                .transition(.opacity)
            }
            .animation(Motion.gentle(reduceMotion), value: model.sidebarScope)
            .padding(.horizontal, Space.ms)
            .padding(.bottom, Space.m)
        }
        .scrollIndicators(.never)

        // Pinned to the bottom; its bottom edge lines up with the end of the thread list.
        // Sits evenly in the corner: its ink as far from the left edge as from the bottom (and as Aa's from its
        // corner's edges).
        AccountsButton()
            .frame(height: Theme.chromeIconBox)
            .padding(.leading, Theme.gearCornerInset)
            .padding(.top, Space.s)
            .padding(.bottom, Theme.gearCornerInset)
        }
        // The column's full width whatever it holds (the gear keeps its corner even with nothing listed).
        // The column's full width whatever it holds (the gear keeps its corner even with nothing listed).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.bg)
        .overlay(alignment: .topLeading) { pickerMenu }
        .onChange(of: visibleAccounts.map(\.email), initial: true) { model.fitSelectionToSidebar() }
    }

    // MARK: Account

    /// A quiet select (a faint rounded outline) showing the chosen account, always (with one account too, so there's
    /// a way to add another).
    @ViewBuilder
    private var accountHeader: some View {
        if !visibleAccounts.isEmpty {
            Button { withAnimation(Motion.flow(reduceMotion)) { pickerOpen.toggle() } } label: {
                // The up/down chevron, the account's colour, then its name.
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    // Centred on the name's middle, so the row's baseline is the name's (the header band's line).
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: Glyph.mini, weight: .semibold))
                        .foregroundStyle(palette.muted)
                        .alignmentGuide(.firstTextBaseline) { $0.height / 2 + SenderAvatar.nameOpticalMiddle }
                    if let scope = model.sidebarScope {
                        accountMark(scope)
                            .alignmentGuide(.firstTextBaseline) { $0.height / 2 + SenderAvatar.nameOpticalMiddle }
                            .transition(.opacity)
                    }
                    Text(title(model.sidebarScope)).font(TypeScale.ui).foregroundStyle(palette.fg).lineLimit(1)
                        #if DEBUG
                        .modifier(LayoutProbe.BaselineLogger(name: "baseline-picker"))
                        #endif
                    Spacer(minLength: Space.xs)
                }
                .padding(.horizontal, Space.ms)
                .frame(height: Control.rowHeight)
                .overlay(RoundedRectangle(cornerRadius: Radius.pill, style: .continuous)
                    .strokeBorder(palette.outline, lineWidth: Line.hairline))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .accessibilityLabel("Account: \(title(model.sidebarScope))")
            .accessibilityHint("Choose which account's mail to show")
        }
    }

    /// An account whose sign-in expired: one calm note above the mailboxes, with a way back in. The rest of the
    /// account (its mail, colour, nickname, settings) stays as it was.
    @ViewBuilder
    private var reauthLine: some View {
        if let account = visibleAccounts.first(where: { $0.needsReauth && $0.email == model.sidebarScope }) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Sign in again to keep syncing.")
                    .font(TypeScale.caption)
                    .foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Sign in") { model.signInAgain(account.email) }
                    .buttonStyle(QuietTextButtonStyle(tint: palette.alert))
                    .disabled(model.isSigningIn)
            }
            .padding(.horizontal, Space.ms)   // on the mailbox labels' line
            .transition(.opacity)
        }
    }

    /// The account's colour dot.
    private func accountMark(_ email: String) -> some View {
        Circle().fill(Theme.accountColor(model.accountColorIndex(email), dark: palette.colorScheme == .dark))
            .frame(width: Dot.small, height: Dot.small)
    }

    private func title(_ email: String?) -> String { email.map(model.accountTitle) ?? "" }

    /// The picker's menu: an in-app panel under the select, each account, then "+ Add account". A click outside
    /// closes it.
    @ViewBuilder
    private var pickerMenu: some View {
        if pickerOpen {
            ZStack(alignment: .topLeading) {
                Color.black.opacity(Tone.invisibleHitArea)
                    .onTapGesture { withAnimation(Motion.flow(reduceMotion)) { pickerOpen = false } }
                VStack(alignment: .leading, spacing: Space.hair) {
                    ForEach(visibleAccounts) { pickerRow($0.email) }
                    Rectangle().fill(palette.outline).frame(height: Line.hairline)
                        .padding(.vertical, Space.xs)
                    addAccountRow
                }
                .padding(Space.xs)
                .popupSurface(palette)
                .background(PanelEscapeCatcher { withAnimation(Motion.flow(reduceMotion)) { pickerOpen = false } })
                .padding(.horizontal, Space.ms)
                .padding(.top, Theme.pickerMenuTop(bodySize: model.reader.bodySize))
                .transition(Motion.panel(reduceMotion, anchor: .top))
            }
        }
    }

    /// "+ Add account": closes the menu and opens Settings on Accounts.
    private var addAccountRow: some View {
        Button {
            withAnimation(Motion.flow(reduceMotion)) { pickerOpen = false; model.openSettings(.accounts) }
        } label: {
            HStack(spacing: Space.s) {
                Image(systemName: "plus")
                    .font(.system(size: Glyph.small, weight: .medium))
                    .foregroundStyle(palette.muted)
                    .frame(width: Dot.small)
                Text("Add account").font(TypeScale.ui).foregroundStyle(palette.muted)
                Spacer(minLength: Space.s)
            }
            .padding(.horizontal, Space.s)
            .frame(height: Control.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
    }

    private func pickerRow(_ email: String) -> some View {
        let chosen = model.sidebarScope == email
        return Button {
            withAnimation(Motion.flow(reduceMotion)) { pickerOpen = false; model.chooseSidebarAccount(email) }
        } label: {
            HStack(spacing: Space.s) {
                accountMark(email)
                Text(title(email)).font(TypeScale.ui).foregroundStyle(palette.fg).lineLimit(1)
                Spacer(minLength: Space.s)
                // Its Inbox's new mail or its total (Settings › Layout; pitches aside), or that it's signed out.
                if accounts.first(where: { $0.email == email })?.needsReauth == true {
                    Text("Signed out").font(TypeScale.caption).foregroundStyle(palette.alert)
                } else if case let count = model.accountCount(labels, account: email), count > 0 {
                    Text("\(count)").font(TypeScale.caption.monospacedDigit()).foregroundStyle(palette.muted)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, Space.s)
            .frame(height: Control.rowHeight)
            // The chosen account: a quiet fill (no checkmark beside the count).
            .background(RoundedRectangle(cornerRadius: Radius.pill, style: .continuous)
                .fill(chosen ? palette.card : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
    }

    // MARK: Mailboxes

    struct MailboxItem {
        let id: String
        let title: String
        let mailbox: Mailbox
        let count: Int
    }

    /// The chosen account's mailboxes (or all accounts'), in Gmail's order.
    private var items: [MailboxItem] {
        if let scope = model.sidebarScope {
            // The Assistant first, above Inbox.
            let assistant = MailboxItem(id: LabelCatalog.assistant, title: "Assistant",
                                        mailbox: .account(email: scope, labelId: LabelCatalog.assistant), count: 0)
            return [assistant] + LabelCatalog.sorted(labels.filter { $0.accountEmail == scope && $0.labelId != LabelCatalog.pitches }).map {
                MailboxItem(id: $0.labelId, title: $0.name, mailbox: .account(email: scope, labelId: $0.labelId),
                            count: count($0.labelId, account: scope))
            }
        }
        return LabelCatalog.unifiedLabels.filter { $0 != LabelCatalog.pitches }.map { id in
            MailboxItem(id: id, title: LabelCatalog.displayName(for: id, fallback: id), mailbox: .unified(labelId: id),
                        count: count(id, account: nil))
        }
    }

    /// Inbox, Starred, Sent and Drafts always show; the rest wait under "More" (remembered). The open mailbox stays
    /// in view even when More is closed.
    static let alwaysShown: Set<String> = [LabelCatalog.assistant, "INBOX", "STARRED", "SENT", "DRAFT"]

    @ViewBuilder
    private func mailboxRows(_ items: [MailboxItem]) -> some View {
        let shown = items.filter { Self.alwaysShown.contains($0.id) }, rest = items.filter { !Self.alwaysShown.contains($0.id) }
        let open = model.sidebarMoreOpen
        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
            row(item).revealRow(index: index)
                #if DEBUG
                .modifier(LayoutProbe.FrameLogger(name: "sidebar-row-\(index)"))
                #endif
                // The Assistant a little apart from the mailboxes (the same gap as above More).
                .padding(.bottom, item.id == LabelCatalog.assistant ? Space.sm : Space.none)
        }
        if !rest.isEmpty {
            MoreToggle(open: open) { withAnimation(Motion.reveal(reduceMotion)) { model.toggleSidebarMore() } }
                .padding(.top, Space.sm)   // a little apart from the mailboxes above
            Collapsible(isExpanded: open) {
                VStack(alignment: .leading, spacing: Space.hair) {
                    ForEach(Array(rest.enumerated()), id: \.element.id) { index, item in
                        row(item).revealRow(index: shown.count + index)
                    }
                }
            }
            if !open, let current = rest.first(where: { isSelected($0) }) {
                row(current).transition(Motion.insertion(reduceMotion))
            }
        }
    }

    private func isSelected(_ item: MailboxItem) -> Bool {
        model.selection == item.mailbox || (item.id == "INBOX" && model.selection?.labelId == LabelCatalog.pitches
            && model.selection?.accountEmail == item.mailbox.accountEmail)
    }

    private func row(_ item: MailboxItem) -> some View {
        let assistant = item.id == LabelCatalog.assistant
        return SidebarRow(title: item.title, count: item.count, isSelected: isSelected(item),
                          glyph: assistant ? "sparkles" : nil) {
            withAnimation(Motion.flow(reduceMotion)) { model.select(item.mailbox) }
        }
    }

    /// Inbox: unread, less the pitches sorted out of it. Pitches: its unread. Others: none.
    private func count(_ labelId: String, account: String?) -> Int {
        switch labelId {
        case "INBOX": model.inboxUnreadShown(labels, account: account)
        case LabelCatalog.pitches: model.unreadPitches(account: account)
        default: 0
        }
    }
}

struct SidebarRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let count: Int
    let isSelected: Bool
    /// A small glyph hanging just left of the title, in the row's own padding (the title stays on the labels' edge).
    var glyph: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(Theme.body)
                    .foregroundStyle(isSelected ? palette.fg : palette.fgSoft)
                    .lineLimit(1)
                    .overlay(alignment: .leading) {
                        if let glyph {
                            Image(systemName: glyph)
                                .font(.system(size: Glyph.tiny, weight: .semibold))
                                .foregroundStyle(palette.muted)
                                .frame(width: Theme.sidebarGlyphWidth)
                                .offset(x: -(Theme.sidebarGlyphWidth + Theme.sidebarGlyphGap))
                                .accessibilityHidden(true)
                        }
                    }
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(Theme.caption)
                        .foregroundStyle(palette.muted)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, Space.ms)
            .frame(height: Control.iconBox)
            .cardSurface(isSelected: isSelected, isHovered: hovering, restingFill: .clear,
                         cornerRadius: Theme.pillRadius, palette: palette)
            .animation(Motion.hover, value: hovering)
            .animation(Motion.gentle(reduceMotion), value: isSelected)
            .animation(Motion.gentle(reduceMotion), value: count)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
    }
}

/// Quiet gear at the bottom of the sidebar; opens the accounts panel.
struct AccountsButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { withAnimation(Motion.flow(reduceMotion)) { model.openSettings() } } label: {
            ChromeIcon(systemName: "gearshape")
        }
        // The same glyph size and hover square as "Aa" at the top right.
        .buttonStyle(ChromeIconButtonStyle())
        #if DEBUG
        .modifier(LayoutProbe.FrameLogger(name: "gear"))
        #endif
        .help("Settings (\u{2318},)")
        .accessibilityLabel("Settings")
    }
}


/// Keeps the Dock icon's badge on the Inbox's unread count (all accounts).
struct DockBadge: View {
    @Environment(AppModel.self) private var model
    @Query private var labels: [MailLabel]

    var body: some View {
        let badge = AppModel.dockBadge(unread: model.inboxUnreadShown(labels),
                                       enabled: model.showsDockBadge)
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: badge, initial: true) { _, badge in
                guard !LaunchMode.current.inMemory else { return }
                NSApp.dockTile.badgeLabel = badge
            }
            .accessibilityHidden(true)
    }
}

/// "More" / "Fewer" after Drafts: quiet text and the shared chevron, turning as it opens.
struct MoreToggle: View {
    let open: Bool
    let toggle: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            // Just the word, a size below the mailbox names, on their text line; it crossfades between the two.
            ZStack(alignment: .leading) {
                Text("More").opacity(open ? 0 : 1)
                Text("Fewer").opacity(open ? 1 : 0)
            }
            .font(TypeScale.caption)
            .animation(Motion.gentle(), value: open)
            .foregroundStyle(hovering ? palette.fg : palette.muted)
            .padding(.horizontal, Space.ms)
            .frame(height: Control.height, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .accessibilityLabel(open ? "Show fewer mailboxes" : "Show more mailboxes")
    }
}

/// A row in the account picker: the hover tone of a sidebar pill.
struct PickerRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowBody(configuration: configuration) }
    private struct RowBody: View {
        let configuration: Configuration
        @Environment(\.palette) private var palette
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: Radius.pill, style: .continuous)
                    .fill(hovering ? palette.cardHover : .clear))
                .onHover { hovering = $0 }
                .animation(Motion.hover, value: hovering)
        }
    }
}
