import SwiftUI

/// Three open panes on one continuous background, no dividing lines: sidebar, thread list, reading pane.
/// There's no toolbar; each column starts with a quiet chrome bar (window drag area, traffic lights over the sidebar).
struct MailView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @State private var trafficLightCenterY: CGFloat = 20
    @State private var trafficLightMaxX: CGFloat = 62
    /// How many threads the list has loaded; grows a page at a time as you scroll, resets per mailbox.
    @State private var listLimit = Theme.listPageSize
    /// The window's width, which decides the list's width, the email's margins and whether the sidebar fits.
    @State private var windowWidth: CGFloat = 1440
    @Namespace private var chrome

    var body: some View {
        let layout = PaneLayout.compute(width: windowWidth, sidebarWanted: !model.isSidebarCollapsed)
        let collapsed = model.isSidebarCollapsed || layout.sidebarAutoHidden
        HStack(spacing: Space.none) {
            // Sidebar: one animated width (0 <-> sidebar + gutter) drives the collapse; the content keeps its
            // own width and is clipped, so nothing squeezes and the columns to the right move in lockstep.
            VStack(spacing: Space.none) {
                ChromeBar(trailingInset: Theme.chromeSidebarTrailingInset) {
                    if !collapsed { compose }
                }
                SidebarView()
                    .opacity(collapsed ? 0 : 1)
                    .animation(Motion.sidebarContent(opening: !collapsed, reduceMotion: reduceMotion), value: collapsed)
            }
            .frame(width: Theme.sidebarWidth)
            .padding(.trailing, Theme.paneGutter)
            .frame(width: collapsed ? 0 : Theme.sidebarWidth + Theme.paneGutter, alignment: .leading)
            .clipped()
            .accessibilityHidden(collapsed)
            #if DEBUG
            .modifier(LayoutProbe.FrameLogger(name: "sidebar"))
            #endif

            if model.layout == .list {
                stackedArea
                    .environment(\.readingMargin, PaneLayout.margin(forArea: windowWidth - (collapsed ? 0 : PaneLayout.sidebarSpace)))
            } else {
                listColumn
                    .overlay(alignment: .bottom) { ListToast().padding(.bottom, Theme.columnBottomInset) }
                    .frame(width: layout.listWidth)
                    #if DEBUG
                    .modifier(LayoutProbe.FrameLogger(name: "list"))
                    #endif
                    .padding(.trailing, Theme.paneGutter)
                // Reaches back under the cards' inset and the gutter, so the email is centred between the cards and
                // the window's edge.
                readingColumn
                    .padding(.leading, -PaneLayout.overlap)
                    .environment(\.readingMargin, layout.readingMargin)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .onChange(of: layout.sidebarAutoHidden, initial: true) { _, hidden in
            withAnimation(Motion.flow(reduceMotion)) { model.setSidebarAutoHidden(hidden) }
        }
        .animation(Motion.flow(reduceMotion), value: layout.sidebarAutoHidden)
        .background(palette.bg)
        .blur(radius: model.isModalOpen && !reduceMotion ? Theme.settingsBlur : 0)
        .animation(Motion.palette(reduceMotion), value: model.isModalOpen)
        .overlay(alignment: .topLeading) {
            SidebarToggleButton()
                .frame(height: Theme.chromeControlHeight)
                .offset(x: trafficLightMaxX + Theme.sidebarToggleGap,
                        y: trafficLightCenterY - Theme.chromeControlHeight / 2)
        }
        .overlay { panels }
        .background(DockBadge())
        .background(SpamKeyMonitor())
        // A very faint paper grain over everything, panels included (fixed to the window, ignores the mouse).
        .overlay {
            PaperGrainOverlay(strength: model.reader.paperTexture, tint: palette.grainTint, dark: model.reader.darkMode)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background(TrafficLightReader { centerY, maxX in
            trafficLightCenterY = centerY
            trafficLightMaxX = maxX
        })
        .environment(\.trafficLightCenterY, trafficLightCenterY)
        .environment(\.trafficLightMaxX, trafficLightMaxX)
        .ignoresSafeArea(edges: .top)
        .coordinateSpace(name: Self.space)
        #if DEBUG
        .modifier(LayoutProbe.FrameLogger(name: "window"))
        #endif
    }

    /// The open in-window panel, over a transparent catcher that closes it on any outside click
    /// (that click does nothing else). Esc closes too.
    @ViewBuilder
    private var panels: some View {
        let close = { withAnimation(Motion.flow(reduceMotion)) { model.closePanel() } }
        ZStack {
            if model.openPanel == .reader {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
            }
            if model.isModalOpen {
                // Settings and the other popups soften the window behind them (blur + light warm tint);
                // clicking there closes them.
                palette.scrim
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(Motion.flow(reduceMotion)) { model.closeModal() } }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if model.openPanel == .reader {
                ReaderSettingsPanel()
                    .panelSurface(palette)
                    #if DEBUG
                    .modifier(LayoutProbe.FrameLogger(name: "readerPanel"))
                    #endif
                    .background(PanelEscapeCatcher(close: close))
                    .padding(.top, trafficLightCenterY + Theme.chromeControlHeight / 2 + Theme.panelGap)
                    .padding(.trailing, Theme.panelEdgeInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(Motion.panel(reduceMotion, anchor: .topTrailing))
            }
            if model.openPanel == .settings {
                GeometryReader { geometry in
                    let available = CGSize(width: geometry.size.width - 2 * Theme.settingsMinMargin,
                                           height: geometry.size.height - 2 * Theme.settingsMinMargin)
                    // Centered in the window.
                    SettingsPanel(close: close, available: available)
                        .popupSurface(palette)
                        #if DEBUG
                        .modifier(LayoutProbe.FrameLogger(name: "settingsPanel"))
                        #endif
                        .background(PanelEscapeCatcher(close: close))
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
                .transition(Motion.panel(reduceMotion, anchor: .center))
            }
            // Mark Spam and the Trash card: centred like Settings, on the same surface.
            if model.spamMenu != nil {
                SpamMenuCard()
                    .popupSurface(palette)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(Motion.panel(reduceMotion, anchor: .center))
            } else if model.isTrashCardShowing {
                TrashConfirmCard()
                    .popupSurface(palette)
                    .background(PanelEscapeCatcher { withAnimation(Motion.flow(reduceMotion)) { model.closeModal() } })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(Motion.panel(reduceMotion, anchor: .center))
            }
        }
        .animation(Motion.flow(reduceMotion), value: model.spamMenu?.threadKey)
        .animation(Motion.flow(reduceMotion), value: model.isTrashCardShowing)
    }

    /// The cards, with the compose icon and search line above them.
    private var listColumn: some View {
        let collapsed = model.sidebarHidden
        return VStack(spacing: Space.none) {
            // Side by side, the email's paper reaches back under the list's right edge (by PaneLayout.overlap):
            // the icons sit clear of it, right-aligned with the cards, so their hover shape is never cut off.
            // List layout: Aa is the list's last icon, at the window's corner, so the row takes the corner inset.
            ChromeBar(trailingInset: model.layout == .sideBySide ? Theme.listChromeTrailingInset
                                                                  : Theme.chromeTrailingInset) {
                HStack(spacing: Theme.chromeIconSpacing) {
                    if collapsed { compose }
                    // List layout: the list has the window to itself, so "Aa" lives here too (an open email
                    // brings its own, in the same place).
                    if model.layout == .list { ReaderControls() }
                }
            }
            // The mailbox's name (or the Inbox / Pitches tabs) in the shared header band, pinned while the list
            // scrolls; a ⌘R refresh shows as a faint shimmer along its top.
            MailboxHeading()
                .overlay(alignment: .top) { RefreshShimmer(active: model.isManualRefreshing) }
            if model.searchQuery != nil {
                SearchLine()
                    .padding(.horizontal, Theme.searchLineInset)
                    .padding(.bottom, Space.ms)
                    .transition(Motion.insertion(reduceMotion))
            }
            Group {
                if model.isSearchActive, let mailbox = model.selection ?? .unifiedInbox as Mailbox? {
                    ThreadListView(mailbox: mailbox, search: model.appliedSearch)
                        .id("search")
                        .transition(.opacity)
                } else if let mailbox = model.selection {
                    ThreadListView(mailbox: mailbox, limit: listLimit) { listLimit += Theme.listPageSize }
                        .id(mailbox)
                        .transition(Motion.tabSwitch(model.tabDirection, reduceMotion))
                } else {
                    Color.clear
                }
            }
            .animation(Motion.gentle(reduceMotion), value: model.selection)
            .animation(Motion.gentle(reduceMotion), value: model.isSearchActive)
            .onChange(of: model.selection) { listLimit = Theme.listPageSize }
        }
    }

    /// The reading pane under its chrome ("Aa").
    private var readingColumn: some View {
        VStack(spacing: Space.none) {
            ReadingChrome()
            ReadingPane()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.paper)
        #if DEBUG
        .modifier(LayoutProbe.FrameLogger(name: "reading"))
        #endif
    }

    /// List layout: the cards stacked at a comfortable width; an email opens over the whole area with a back
    /// arrow. The list stays underneath (hidden), so it keeps its scroll position and j/k keep working.
    private var stackedArea: some View {
        let reading = model.showsListReader
        return ZStack {
            listColumn
                .frame(maxWidth: Theme.stackedListWidth)
                .frame(maxWidth: .infinity)
                .opacity(reading ? 0 : 1)
                .scaleEffect(reading && !reduceMotion ? Theme.stackedListRecede : 1)
                .allowsHitTesting(!reading)
                .accessibilityHidden(reading)
            if reading {
                readingColumn
                    .transition(Motion.stackedReader(reduceMotion))
            }
        }
        .animation(Motion.flow(reduceMotion), value: reading)
        // Over the list or the open email alike (the list is hidden while an email is open).
        .overlay(alignment: .bottom) { ListToast().padding(.bottom, Theme.columnBottomInset) }
    }

    private static let space = "mail"

    /// New message lives in the sidebar's strip (where refresh used to be; ⌘R refreshes now), or the list's when
    /// the sidebar is hidden, and glides between them.
    private var compose: some View {
        QuietIconButton(systemName: "square.and.pencil", label: "New message", shortcut: "C") {
            withAnimation(Motion.flow(reduceMotion)) { model.startNewMessage() }
        }
        .matchedGeometryEffect(id: "compose", in: chrome)
    }
}

/// Quiet glyph that shows and hides the sidebar, just right of the traffic lights.
struct SidebarToggleButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { withAnimation(Motion.flow(reduceMotion)) { model.toggleSidebar() } } label: {
            ChromeIcon(systemName: "sidebar.left")
        }
        .buttonStyle(ChromeIconButtonStyle())
        .help(model.sidebarHidden ? "Show Sidebar (\u{2303}\u{2318}S)" : "Hide Sidebar (\u{2303}\u{2318}S)")
        .accessibilityLabel(model.sidebarHidden ? "Show Sidebar" : "Hide Sidebar")
    }
}

/// Quiet refresh glyph for the sidebar's top row. Spins while syncing.
struct RefreshButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { Task { await model.refresh() } } label: {
            SpinningGlyph(systemName: "arrow.clockwise", isSpinning: model.isSyncing)
        }
        .buttonStyle(ChromeIconButtonStyle())
        .help("Refresh (\u{21E7}\u{2318}R)")
        .accessibilityLabel(model.isSyncing ? "Refreshing" : "Refresh")
    }
}

/// The quiet search line at the top of the list: glyph, plain text, no box. Esc clears and closes; Enter also
/// asks Gmail (real accounts).
struct SearchLine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Glyph.regular))
                .foregroundStyle(palette.muted)
            PlainTextField(text: model.searchQuery ?? "", color: NSColor(palette.fg), autoFocus: true,
                           placeholder: "Search", placeholderColor: NSColor(palette.muted),
                           font: Theme.searchNSFont,
                           onEscape: { withAnimation(Motion.flow(reduceMotion)) { model.closeSearch() } },
                           onSubmit: { model.submitSearch() }) { model.setSearchQuery($0) }
                .accessibilityLabel("Search")
            if model.isSearchingRemote {
                ProgressView().controlSize(.mini)
            }
        }
        .frame(height: Control.iconBox)
    }
}

/// While a ⌘R refresh runs: a hairline at the top of the list with a soft light passing along it. Quiet, then gone.
struct RefreshShimmer: View {
    let active: Bool
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -0.4

    var body: some View {
        GeometryReader { geometry in
            LinearGradient(colors: [palette.muted.opacity(0), palette.muted.opacity(Tone.shimmer), palette.muted.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: geometry.size.width * 0.4)
                .offset(x: geometry.size.width * phase)
        }
        .frame(height: Line.shimmer)
        .clipped()
        .opacity(active ? 1 : 0)
        .animation(Motion.gentle(reduceMotion), value: active)
        .onChange(of: active, initial: true) { _, running in
            guard running, !reduceMotion else { return }
            phase = -0.4
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: false)) { phase = 1 }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
