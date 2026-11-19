import SwiftData
import SwiftUI

struct SidebarView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Query(sort: \MailAccount.addedAt) private var accounts: [MailAccount]
    @Query private var labels: [MailLabel]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lx) {
                section(id: "unified", title: "All accounts") {
                    mailboxRows(section: "unified", LabelCatalog.unifiedLabels.filter { $0 != LabelCatalog.pitches }.map { id in
                        MailboxItem(id: id, title: LabelCatalog.displayName(for: id, fallback: id),
                                    mailbox: .unified(labelId: id), count: count(id, account: nil))
                    })
                }

                ForEach(accounts.filter { !$0.isHidden }) { account in
                    section(id: account.email, title: account.nickname.isEmpty ? account.email : account.nickname,
                            account: account.email, needsReauth: account.needsReauth) {
                        mailboxRows(section: account.email, LabelCatalog.sorted(labels.filter {
                            $0.accountEmail == account.email && $0.labelId != LabelCatalog.pitches
                        }).map { label in
                            MailboxItem(id: label.labelId, title: label.name,
                                        mailbox: .account(email: account.email, labelId: label.labelId),
                                        count: count(label.labelId, account: account.email))
                        })
                    }
                    .contextMenu {
                        Button("Hide \(account.nickname.isEmpty ? account.email : account.nickname)") {
                            withAnimation(Motion.flow(reduceMotion)) { model.setHidden(true, for: account.email) }
                        }
                    }
                    .transition(Motion.insertion(reduceMotion))
                }
            }
            .padding(.horizontal, Space.ms)
            .padding(.vertical, Space.m)
        }
        .scrollIndicators(.never)

        // Pinned to the bottom; its bottom edge lines up with the end of the thread list.
        // Mirrors "Aa" at the top right: as far from the window's left edge as Aa is from its right, and centred
        // as far up from the bottom as Aa's centre is down from the top.
        AccountsButton()
            .frame(height: Theme.chromeIconBox)
            .padding(.leading, Theme.chromeTrailingInset)
            .padding(.top, Space.s)
            .padding(.bottom, Theme.gearBottomInset)
        }
        .background(palette.bg)
    }

    struct MailboxItem {
        let id: String
        let title: String
        let mailbox: Mailbox
        let count: Int
    }

    /// The everyday mailboxes always show; the rest (Scheduled, Archive, Spam, Trash, labels) wait under "More",
    /// remembered per section. The open mailbox stays in view even when More is closed.
    static let alwaysShown: Set<String> = ["INBOX", "STARRED", "IMPORTANT", "SENT", "DRAFT"]

    @ViewBuilder
    private func mailboxRows(section: String, _ items: [MailboxItem]) -> some View {
        let shown = items.filter { Self.alwaysShown.contains($0.id) }, rest = items.filter { !Self.alwaysShown.contains($0.id) }
        let open = model.isMoreOpen(section)
        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in row(item).revealRow(index: index) }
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
        MoreToggle(open: open) {
            withAnimation(Motion.reveal(reduceMotion)) { model.toggleMore(section) }
        }
    }

    private func isSelected(_ item: MailboxItem) -> Bool {
        model.selection == item.mailbox || (item.id == "INBOX" && model.selection?.labelId == LabelCatalog.pitches
            && model.selection?.accountEmail == item.mailbox.accountEmail)
    }

    private func row(_ item: MailboxItem) -> some View {
        SidebarRow(title: item.title, count: item.count, isSelected: isSelected(item)) { model.select(item.mailbox) }
    }

    /// Inbox: unread, less the pitches sorted out of it. Pitches: its unread. Others: none.
    private func count(_ labelId: String, account: String?) -> Int {
        switch labelId {
        case "INBOX": model.inboxUnreadShown(labels, account: account)
        case LabelCatalog.pitches: model.unreadPitches(account: account)
        default: 0
        }
    }

    @ViewBuilder
    private func section<Content: View>(id: String, title: String, account: String? = nil, needsReauth: Bool = false,
                                        @ViewBuilder content: () -> Content) -> some View {
        let collapsed = model.isCollapsed(id)
        VStack(alignment: .leading, spacing: Space.hair) {
            HStack {
                Button { withAnimation(Motion.reveal(reduceMotion)) { model.toggleSection(id) } } label: {
                    HStack(spacing: Space.sm) {
                        DisclosureChevron(isExpanded: !collapsed)
                        if let account {
                            // The account's colour, as on its new-mail dots.
                            Circle()
                                .fill(Theme.accountColor(model.accountColorIndex(account), dark: palette.colorScheme == .dark))
                                .frame(width: Dot.small, height: Dot.small)
                            Text(title).font(Theme.caption).foregroundStyle(palette.muted).lineLimit(1)
                        } else {
                            SectionLabel(text: title)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel("\(title), \(collapsed ? "collapsed" : "expanded")")
                .accessibilityHint(collapsed ? "Show mailboxes" : "Hide mailboxes")
                Spacer()
                if needsReauth {
                    Button("Sign in") { model.addAccount() }
                        .buttonStyle(.plain)
                        .font(Theme.caption)
                        .foregroundStyle(palette.alert)
                }
            }
            .padding(.horizontal, Space.ms)
            .padding(.bottom, collapsed ? 0 : Space.sm)
            Collapsible(isExpanded: !collapsed) {
                VStack(alignment: .leading, spacing: Space.hair) { content() }
            }
        }
    }
}

struct SidebarRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(Theme.body)
                    .foregroundStyle(isSelected ? palette.fg : palette.fgSoft)
                    .lineLimit(1)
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

/// "More" / "Fewer" under a section's Inbox: quiet text with a small chevron that turns as it opens.
struct MoreToggle: View {
    let open: Bool
    let toggle: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Space.sm) {
                // The same chevron as the section headings, so the arrows match.
                DisclosureChevron(isExpanded: open)
                Text(open ? "Fewer" : "More")
                    .font(TypeScale.caption)
            }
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
