import SwiftUI

/// The right-hand pane: a single centered column of the open conversation, with a quiet control bar.
struct ReadingPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if let thread = model.openThread {
                ReadingColumn(thread: thread, bodySize: model.reader.bodySize)
                    .id(thread.key)
                    .transition(Motion.page(reduceMotion))
            } else {
                Text("No conversation selected")
                    .font(Theme.body)
                    .foregroundStyle(palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .animation(Motion.gentle(reduceMotion), value: model.openThread?.key)
    }
}

struct ReadingColumn: View {
    let thread: OpenThread
    let bodySize: Double
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SelectableText(text: Theme.readingSubjectText(thread.subject, bodySize: bodySize, palette: palette),
                               highlight: palette.highlight)
                    .padding(.bottom, Theme.readingMessageSpacing)

                if thread.isLoading && thread.messages.isEmpty {
                    Text("Loading…")
                        .font(Theme.body)
                        .foregroundStyle(palette.muted)
                } else if thread.messages.isEmpty {
                    Text("This conversation couldn't be loaded.")
                        .font(Theme.body)
                        .foregroundStyle(palette.muted)
                }

                ForEach(Array(thread.messages.enumerated()), id: \.element.id) { index, message in
                    if index > 0 {
                        Hairline()
                            .padding(.vertical, Theme.readingMessageSpacing)
                    }
                    MessageView(message: message, bodySize: bodySize)
                        .id(message.id)
                }
            }
            .frame(maxWidth: Theme.readingColumnWidth, alignment: .leading)
            .padding(.horizontal, Theme.readingHorizontalMargin)
            .padding(.top, Theme.readingTopMargin)
            .padding(.bottom, Theme.readingBottomMargin)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .animation(Motion.flow(reduceMotion), value: bodySize)
        .onAppear { showLatest(proxy) }
        .onChange(of: thread.messages.count) { showLatest(proxy) }
        }
    }

    /// A conversation opens already positioned at its newest message: no scrolling motion.
    private func showLatest(_ proxy: ScrollViewProxy) {
        guard thread.messages.count > 1, let latest = thread.messages.last else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(latest.id, anchor: .top)
        }
    }
}

struct MessageView: View {
    let message: ThreadMessage
    let bodySize: Double
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(message.from)
                    .font(Theme.readingSender)
                    .foregroundStyle(palette.fg)
                Text(MailDateText.reading(message.date))
                    .font(Theme.readingDate)
                    .foregroundStyle(palette.muted)
                Spacer(minLength: 0)
            }
            .padding(.bottom, Theme.readingParagraphSpacing(bodySize))

            SelectableText(text: Theme.readingBodyText(message.paragraphs, size: bodySize, palette: palette),
                           highlight: palette.highlight)
        }
        .accessibilityElement(children: .contain)
    }
}

/// A quiet "Aa" button that opens the reading settings, laid out like a Kindle quick-settings panel.
struct ReaderControls: View {
    @Environment(AppModel.self) private var model
    @State private var showsSettings = false

    var body: some View {
        Button("Aa") { showsSettings.toggle() }
            .buttonStyle(ReaderControlButtonStyle())
            .help("Reading settings")
            .accessibilityLabel("Reading settings")
            .popover(isPresented: $showsSettings, arrowEdge: .bottom) {
                ReaderSettingsPanel()
                    .environment(\.palette, model.reader.palette)
                    .preferredColorScheme(model.reader.palette.colorScheme)
            }
    }
}

struct ReaderSettingsPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.toggleDarkMode() } label: {
                Label("Dark Mode", systemImage: "circle.lefthalf.filled")
            }
            .buttonStyle(RoundToggleButtonStyle(isOn: model.reader.darkMode))
            .accessibilityAddTraits(model.reader.darkMode ? .isSelected : [])
            .frame(maxWidth: .infinity)
            .padding(.bottom, 16)

            Hairline()
                .padding(.bottom, 16)

            Text("Warmth")
                .font(Theme.bodyStrong)
                .foregroundStyle(palette.fg)
            ReaderSlider(value: Binding(get: { model.reader.warmth }, set: { model.setWarmth($0) }),
                         range: ReaderSettings.warmthRange, label: "Warmth")
                .padding(.top, 14)
                .padding(.bottom, 12)

            Text("Text size")
                .font(Theme.bodyStrong)
                .foregroundStyle(palette.fg)
            ReaderSlider(value: Binding(get: { model.reader.bodySize }, set: { model.setTextSize($0) }),
                         range: ReaderSettings.bodySizeRange, label: "Text size")
                .padding(.top, 14)
        }
        .padding(20)
        .frame(width: 300)
        .background(palette.paper)
    }
}

/// Selectable reading text (subject and message bodies): one non-editable TextKit 1 text view per block,
/// so a selection runs across paragraphs. Only one block holds a selection at a time, and the selection is
/// always drawn with the palette's highlighter, active or not, never the system blue or gray.
struct SelectableText: NSViewRepresentable {
    let text: NSAttributedString
    let highlight: Color

    func makeNSView(context: Context) -> ReadingTextView { ReadingTextView.make() }

    func updateNSView(_ view: ReadingTextView, context: Context) {
        if view.textStorage?.isEqual(to: text) != true {
            view.textStorage?.setAttributedString(text)
        }
        view.highlight = NSColor(highlight)
    }

    /// Measures on a separate, throwaway layout: SwiftUI probes several widths while sizing, and resizing the
    /// live text container for a probe would leave the visible text wrapped at the wrong width.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ReadingTextView, context: Context) -> CGSize? {
        var width = proposal.width ?? Theme.readingColumnWidth
        if !width.isFinite || width <= 0 { width = Theme.readingColumnWidth }
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }
}

final class ReadingTextView: NSTextView {
    private static let selectionDidStart = Notification.Name("ReadingTextViewSelectionDidStart")

    /// Owned here: in a hand-built TextKit 1 stack nothing else keeps the storage alive.
    private var ownedStorage: NSTextStorage?
    private var observer: NSObjectProtocol?

    var highlight: NSColor = .yellow {
        didSet {
            guard highlight != oldValue else { return }
            (layoutManager as? HighlighterLayoutManager)?.highlight = highlight
            selectedTextAttributes = [.backgroundColor: highlight]
            needsDisplay = true
        }
    }

    static func make() -> ReadingTextView {
        let storage = NSTextStorage()
        let layout = HighlighterLayoutManager()
        let container = NSTextContainer(size: NSSize(width: Theme.readingColumnWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let view = ReadingTextView(frame: .zero, textContainer: container)
        view.ownedStorage = storage
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.observer = NotificationCenter.default.addObserver(forName: selectionDidStart, object: nil, queue: nil) {
            [weak view] note in
            guard let view, note.object as AnyObject? !== view else { return }
            MainActor.assumeIsolated { view.clearSelection() }
        }
        return view
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func clearSelection() {
        guard selectedRange().length > 0 else { return }
        setSelectedRange(NSRange(location: selectedRange().location, length: 0))
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if selectedRange().length > 0 {
            NotificationCenter.default.post(name: Self.selectionDidStart, object: self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        NotificationCenter.default.post(name: Self.selectionDidStart, object: self)
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        clearSelection()
        return super.resignFirstResponder()
    }
}

/// Draws every selection highlight in the highlighter color, including the inactive/unemphasized state
/// AppKit would otherwise paint gray.
final class HighlighterLayoutManager: NSLayoutManager {
    var highlight: NSColor = .yellow

    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
                                          forCharacterRange charRange: NSRange, color: NSColor) {
        super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: highlight)
    }
}
