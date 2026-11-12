import SwiftUI

/// Three open panes on one continuous background, no dividing lines: sidebar, thread list, reading pane.
/// There's no toolbar; each column starts with a quiet chrome bar (window drag area, traffic lights over the sidebar).
struct MailView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @State private var trafficLightCenterY: CGFloat = 20

    var body: some View {
        HStack(spacing: Theme.paneGutter) {
            VStack(spacing: 0) {
                ChromeBar(trailingInset: Theme.chromeSidebarTrailingInset) { RefreshButton() }
                SidebarView()
            }
            .frame(width: Theme.sidebarWidth)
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
            VStack(spacing: 0) {
                ChromeBar(centerY: Theme.readerControlsCenterY) { ReaderControls() }
                ReadingPane()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(palette.paper)
        }
        .background(palette.bg)
        .background(TrafficLightReader { trafficLightCenterY = $0 })
        .environment(\.trafficLightCenterY, trafficLightCenterY)
        .ignoresSafeArea(edges: .top)
    }
}

/// Quiet refresh glyph for the sidebar's top row. Spins while syncing.
struct RefreshButton: View {
    @Environment(AppModel.self) private var model
    @State private var trafficLightCenterY: CGFloat = 20

    var body: some View {
        Button { Task { await model.refresh() } } label: {
            SpinningGlyph(systemName: "arrow.clockwise", isSpinning: model.isSyncing)
        }
        .buttonStyle(ReaderControlButtonStyle())
        .help("Refresh (\u{21E7}\u{2318}R)")
        .accessibilityLabel(model.isSyncing ? "Refreshing" : "Refresh")
    }
}
