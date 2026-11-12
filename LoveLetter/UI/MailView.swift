import SwiftUI

/// Three panes separated by hairlines: sidebar, thread list, reading pane.
struct MailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: Theme.sidebarWidth)
            Hairline(vertical: true)
            Group {
                if let mailbox = model.selection {
                    ThreadListView(mailbox: mailbox)
                } else {
                    Color.clear
                }
            }
            .frame(width: Theme.listWidth)
            Hairline(vertical: true)
            ReadingPane()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bg)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.isSyncing {
                    ProgressView().controlSize(.small)
                } else {
                    Button { Task { await model.refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(QuietButtonStyle())
                    .foregroundStyle(Theme.muted)
                }
            }
        }
    }
}

struct ReadingPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.selectedThreadKey == nil {
            Text("No conversation selected")
                .font(Theme.body)
                .foregroundStyle(Theme.muted)
        } else {
            // Thread view lands in the next step.
            Text("Thread view comes next")
                .font(Theme.body)
                .foregroundStyle(Theme.muted)
        }
    }
}
