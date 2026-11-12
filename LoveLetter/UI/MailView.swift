import SwiftUI

/// Three panes separated by full-height hairlines: sidebar, thread list, reading pane.
/// There's no toolbar; each column starts with a quiet chrome bar (window drag area, traffic lights over the sidebar).
struct MailView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ChromeBar { RefreshButton() }
                SidebarView()
            }
            .frame(width: Theme.sidebarWidth)
            Hairline(vertical: true)
            VStack(spacing: 0) {
                ChromeBar { EmptyView() }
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
            }
            .frame(width: Theme.listWidth)
            Hairline(vertical: true)
            VStack(spacing: 0) {
                ChromeBar { ReaderControls() }
                ReadingPane()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(palette.paper)
        }
        .background(palette.bg)
        .ignoresSafeArea(edges: .top)
    }
}

/// Quiet refresh glyph for the sidebar's top row. Spins while syncing.
struct RefreshButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { Task { await model.refresh() } } label: {
            SpinningGlyph(systemName: "arrow.clockwise", isSpinning: model.isSyncing)
        }
        .buttonStyle(ReaderControlButtonStyle())
        .help("Refresh (\u{21E7}\u{2318}R)")
        .accessibilityLabel(model.isSyncing ? "Refreshing" : "Refresh")
    }
}
