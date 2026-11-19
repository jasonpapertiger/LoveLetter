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
                    ForEach(Array(LabelCatalog.unifiedLabels.filter { $0 != LabelCatalog.pitches }
                        .enumerated()), id: \.element) { index, id in
                        SidebarRow(title: LabelCatalog.displayName(for: id, fallback: id),
                                   count: count(id, account: nil),
                                   isSelected: model.selection == .unified(labelId: id)
                                    || (id == "INBOX" && model.selection == .unified(labelId: LabelCatalog.pitches))) {
                            model.select(.unified(labelId: id))
                        }
                        .revealRow(index: index)
                    }
                }

                ForEach(accounts.filter { !$0.isHidden }) { account in
                    section(id: account.email, title: account.nickname.isEmpty ? account.email : account.nickname,
                            account: account.email, needsReauth: account.needsReauth) {
                        ForEach(Array(LabelCatalog.sorted(labels.filter {
                            $0.accountEmail == account.email && $0.labelId != LabelCatalog.pitches
                        }).enumerated()), id: \.element.key) { index, label in
                            let mailbox = Mailbox.account(email: account.email, labelId: label.labelId)
                            SidebarRow(title: label.name,
                                       count: count(label.labelId, account: account.email),
                                       isSelected: model.selection == mailbox
                                        || (label.labelId == "INBOX"
                                            && model.selection == .account(email: account.email, labelId: LabelCatalog.pitches))) {
                                model.select(mailbox)
                            }
                            .revealRow(index: index)
                        }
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
