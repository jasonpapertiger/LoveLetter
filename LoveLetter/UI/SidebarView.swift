import SwiftData
import SwiftUI

struct SidebarView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Query(sort: \MailAccount.addedAt) private var accounts: [MailAccount]
    @Query private var labels: [MailLabel]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section(id: "unified", title: "All accounts") {
                    ForEach(Array(LabelCatalog.unifiedLabels.enumerated()), id: \.element) { index, id in
                        SidebarRow(title: LabelCatalog.displayName(for: id, fallback: id),
                                   count: id == "INBOX" ? totalUnreadInbox : 0,
                                   isSelected: model.selection == .unified(labelId: id)) {
                            model.select(.unified(labelId: id))
                        }
                        .revealRow(index: index)
                    }
                }

                ForEach(accounts) { account in
                    section(id: account.email, title: account.email, needsReauth: account.needsReauth) {
                        ForEach(Array(LabelCatalog.sorted(labels.filter { $0.accountEmail == account.email }).enumerated()),
                                id: \.element.key) { index, label in
                            let mailbox = Mailbox.account(email: account.email, labelId: label.labelId)
                            SidebarRow(title: label.name,
                                       count: label.labelId == "INBOX" ? label.unreadCount : 0,
                                       isSelected: model.selection == mailbox) {
                                model.select(mailbox)
                            }
                            .revealRow(index: index)
                        }
                    }
                    .contextMenu {
                        Button("Remove \(account.email)") { model.removeAccount(account.email) }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.never)

        // Pinned to the bottom; its bottom edge lines up with the end of the thread list.
        AccountsButton()
            .frame(height: Theme.sidebarFooterHeight)
            .padding(.leading, Theme.sidebarFooterLeadingInset)
            .padding(.top, 8)
            .padding(.bottom, Theme.columnBottomInset)
        }
        .background(palette.bg)
    }

    private var totalUnreadInbox: Int {
        labels.filter { $0.labelId == "INBOX" }.reduce(0) { $0 + $1.unreadCount }
    }

    @ViewBuilder
    private func section<Content: View>(id: String, title: String, needsReauth: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        let collapsed = model.isCollapsed(id)
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Button { withAnimation(Motion.reveal(reduceMotion)) { model.toggleSection(id) } } label: {
                    HStack(spacing: 6) {
                        DisclosureChevron(isExpanded: !collapsed)
                        if title.contains("@") {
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
            .padding(.horizontal, 10)
            .padding(.bottom, collapsed ? 0 : 6)
            Collapsible(isExpanded: !collapsed) {
                VStack(alignment: .leading, spacing: 1) { content() }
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
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .cardSurface(isSelected: isSelected, isHovered: hovering, restingFill: .clear,
                         cornerRadius: Theme.pillRadius, palette: palette, outlined: false)
            .animation(Motion.hover, value: hovering)
            .animation(Motion.gentle(reduceMotion), value: isSelected)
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
            Image(systemName: "gearshape").font(.system(size: 13, weight: .regular))
        }
        .buttonStyle(ReaderControlButtonStyle())
        .help("Settings (\u{2318},)")
        .accessibilityLabel("Settings")
    }
}

struct AccountRow: View {
    let email: String
    var isDemo = false
    var inset: CGFloat = 12
    let onRemove: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack {
            Text(email)
                .font(Theme.font(13))
                .foregroundStyle(palette.fg)
                .lineLimit(1)
            if isDemo {
                Text("Demo")
                    .font(Theme.font(10, .medium))
                    .foregroundStyle(palette.muted)
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .background(Capsule().fill(palette.navTint))
            }
            Spacer(minLength: 8)
            Button("Remove", action: onRemove)
                .buttonStyle(.plain)
                .font(Theme.caption)
                .foregroundStyle(palette.muted)
                .opacity(hovering ? 1 : 0)
                .accessibilityLabel("Remove \(email)")
        }
        .padding(.horizontal, inset)
        .frame(height: 30)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}
