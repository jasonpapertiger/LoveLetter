import SwiftUI

/// Three panes separated by hairlines: sidebar, thread list, reading pane.
struct MailView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: Theme.sidebarWidth)
            Hairline(vertical: true)
            Group {
                if let mailbox = model.selection {
                    ThreadListView(mailbox: mailbox)
                        .id(mailbox)
                        .transition(.opacity)
                } else {
                    Color.clear
                }
            }
            .animation(Motion.gentle(reduceMotion), value: model.selection)
            .frame(width: Theme.listWidth)
            Hairline(vertical: true)
            ReadingPane()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.paper)
        }
        .background(palette.bg)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.isSyncing {
                    ProgressView().controlSize(.small)
                } else {
                    Button { Task { await model.refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(QuietButtonStyle())
                    .foregroundStyle(palette.muted)
                }
            }
        }
    }
}
