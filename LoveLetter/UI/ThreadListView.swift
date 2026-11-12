import SwiftData
import SwiftUI

struct ThreadListView: View {
    @Environment(\.palette) private var palette
    @Environment(AppModel.self) private var model
    @Query private var threads: [MailThread]
    private let showsAccount: Bool

    init(mailbox: Mailbox) {
        let token = MailThread.token(mailbox.labelId)
        if let email = mailbox.accountEmail {
            _threads = Query(filter: #Predicate<MailThread> { $0.accountEmail == email && $0.labelTokens.contains(token) },
                             sort: \.lastDate, order: .reverse)
            showsAccount = false
        } else {
            _threads = Query(filter: #Predicate<MailThread> { $0.labelTokens.contains(token) },
                             sort: \.lastDate, order: .reverse)
            showsAccount = true
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(threads, id: \.key) { thread in
                    ThreadRow(thread: thread,
                              showsAccount: showsAccount,
                              isSelected: model.selectedThreadKey == thread.key) {
                        model.showThread(thread.key)
                    }
                    Hairline()
                }
            }
        }
        .scrollIndicators(.automatic)
        .background(palette.bg)
        .overlay {
            if threads.isEmpty {
                Text(model.isSyncing ? "Loading…" : "Nothing here")
                    .font(Theme.body)
                    .foregroundStyle(palette.muted)
            }
        }
    }
}

struct ThreadRow: View {
    @Environment(\.palette) private var palette
    let thread: MailThread
    let showsAccount: Bool
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(thread.participants.isEmpty ? " " : thread.participants)
                        .font(thread.isUnread ? Theme.primaryStrong : Theme.primary)
                        .foregroundStyle(thread.isUnread ? palette.fg : palette.fg.opacity(0.7))
                        .lineLimit(1)
                    if thread.messageCount > 1 {
                        Text("\(thread.messageCount)")
                            .font(Theme.caption)
                            .foregroundStyle(palette.muted)
                    }
                    Spacer(minLength: 8)
                    if thread.isStarred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(palette.muted)
                    }
                    Text(MailDateText.short(thread.lastDate))
                        .font(Theme.caption)
                        .foregroundStyle(palette.muted)
                }
                Text(thread.subject)
                    .font(thread.isUnread ? Theme.listSubjectUnread : Theme.listSubject)
                    .foregroundStyle(thread.isUnread ? palette.fg : palette.fg.opacity(0.7))
                    .lineLimit(1)
                Text(thread.snippet)
                    .font(Theme.caption)
                    .foregroundStyle(palette.muted)
                    .lineLimit(1)
                if showsAccount {
                    Text(thread.accountEmail)
                        .font(Theme.font(11))
                        .foregroundStyle(palette.muted.opacity(0.8))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected || hovering ? palette.hover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
    }
}
