import SwiftData
import SwiftUI

struct ThreadListView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Query private var threads: [MailThread]

    init(mailbox: Mailbox) {
        let token = MailThread.token(mailbox.labelId)
        if let email = mailbox.accountEmail {
            _threads = Query(filter: #Predicate<MailThread> { $0.accountEmail == email && $0.labelTokens.contains(token) },
                             sort: \.lastDate, order: .reverse)
        } else {
            _threads = Query(filter: #Predicate<MailThread> { $0.labelTokens.contains(token) },
                             sort: \.lastDate, order: .reverse)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Theme.cardGap) {
                ForEach(threads, id: \.key) { thread in
                    ThreadRow(thread: thread,
                              isSelected: model.selectedThreadKey == thread.key) {
                        model.showThread(thread.key)
                    }
                    .transition(Motion.listRow(reduceMotion))
                }
            }
            .padding(.horizontal, Theme.cardInset)
            .padding(.top, 4)
            .padding(.bottom, Theme.columnBottomInset)
            .animation(Motion.gentle(reduceMotion), value: threads.map(\.key))
        }
        .scrollIndicators(.never)
        .background(palette.bg)
        .overlay {
            if threads.isEmpty {
                Group {
                    if model.isSyncing {
                        Text("Loading\u{2026}").font(Theme.body)
                    } else {
                        Text(Theme.emptyListText).font(Theme.emptyListFont)
                    }
                }
                .foregroundStyle(palette.muted)
                .transition(.opacity)
            }
        }
        .animation(Motion.gentle(reduceMotion), value: threads.isEmpty)
    }
}

struct ThreadRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let thread: MailThread
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(thread.participants.isEmpty ? " " : thread.participants)
                        .font(thread.isUnread ? Theme.listSenderUnread : Theme.listSender)
                        .foregroundStyle(thread.isUnread || isSelected ? palette.fg : palette.fgSoft)
                        .lineLimit(1)
                    if thread.messageCount > 1 {
                        Text("\(thread.messageCount)")
                            .font(Theme.caption)
                            .foregroundStyle(palette.muted)
                    }
                    Spacer(minLength: 8)
                    if thread.hasDraft {
                        Text("Draft")
                            .font(Theme.caption)
                            .foregroundStyle(palette.alert.opacity(0.9))
                            .transition(.opacity)
                    }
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
                    .foregroundStyle(thread.isUnread || isSelected ? palette.fg : palette.fgSoft)
                    .lineLimit(1)
                    .padding(.bottom, Theme.listSubjectBottomSpacing)
                Text(thread.snippet)
                    .font(Theme.caption)
                    .foregroundStyle(isSelected ? palette.fg : palette.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(isSelected: isSelected, isHovered: hovering, restingFill: palette.card,
                         cornerRadius: Theme.cardRadius, palette: palette, outlined: false)
            .animation(Motion.hover, value: hovering)
            .animation(Motion.gentle(reduceMotion), value: isSelected)
            .animation(Motion.gentle(reduceMotion), value: thread.isUnread)
            .animation(Motion.gentle(reduceMotion), value: thread.hasDraft)
            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
    }
}
