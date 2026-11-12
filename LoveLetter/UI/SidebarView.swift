import SwiftData
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \MailAccount.addedAt) private var accounts: [MailAccount]
    @Query private var labels: [MailLabel]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section(title: "All accounts") {
                    ForEach(LabelCatalog.unifiedLabels, id: \.self) { id in
                        SidebarRow(title: LabelCatalog.displayName(for: id, fallback: id),
                                   count: id == "INBOX" ? totalUnreadInbox : 0,
                                   isSelected: model.selection == .unified(labelId: id)) {
                            model.select(.unified(labelId: id))
                        }
                    }
                }

                ForEach(accounts) { account in
                    section(title: account.email, needsReauth: account.needsReauth) {
                        ForEach(LabelCatalog.sorted(labels.filter { $0.accountEmail == account.email })) { label in
                            let mailbox = Mailbox.account(email: account.email, labelId: label.labelId)
                            SidebarRow(title: label.name,
                                       count: label.labelId == "INBOX" ? label.unreadCount : 0,
                                       isSelected: model.selection == mailbox) {
                                model.select(mailbox)
                            }
                        }
                    }
                    .contextMenu {
                        Button("Remove \(account.email)") { model.removeAccount(account.email) }
                    }
                }

                Button("Add account") { model.addAccount() }
                    .buttonStyle(QuietButtonStyle())
                    .foregroundStyle(Theme.muted)
                    .disabled(model.isSigningIn)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        .background(Theme.bg)
    }

    private var totalUnreadInbox: Int {
        labels.filter { $0.labelId == "INBOX" }.reduce(0) { $0 + $1.unreadCount }
    }

    @ViewBuilder
    private func section<Content: View>(title: String, needsReauth: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                if title.contains("@") {
                    Text(title).font(Theme.caption).foregroundStyle(Theme.muted).lineLimit(1)
                } else {
                    SectionLabel(text: title)
                }
                Spacer()
                if needsReauth {
                    Button("Sign in") { model.addAccount() }
                        .buttonStyle(.plain)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.alert)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            content()
        }
    }
}

struct SidebarRow: View {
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
                    .foregroundStyle(isSelected ? Theme.fg : Theme.fg.opacity(0.78))
                    .lineLimit(1)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected || hovering ? Theme.hover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
    }
}
