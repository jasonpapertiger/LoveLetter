import AppKit
import SwiftUI

/// The Assistant: a day planner drawn from the Inbox, set like an old book's contents page. ASSISTANT in spaced small
/// caps over a short rule; TODAY, TOMORROW and UPCOMING as centred headings; under TODAY, each kind of mail as one
/// justified paragraph of short phrases joined by em dashes, ending in dotted leaders to its count; dated items as
/// contents lines with leaders to their time or date. Every phrase opens its email.
struct AssistantView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.readingMargin) private var readingMargin
    @FocusState private var asking: Bool
    @State private var question = ""

    private var bodySize: Double { model.reader.bodySize }

    var body: some View {
        let page = model.assistantPage
        VStack(spacing: Space.none) {
        // The reading pane's chrome ("Aa"), with the question field on its line.
        ReadingChrome()
        ScrollView {
            VStack(spacing: Space.none) {
                AssistantTitle(text: "Assistant", size: bodySize * Theme.assistantTitleScale)
                Rectangle().fill(palette.line).frame(width: Theme.assistantRuleWidth, height: Line.hairline)
                    .padding(.top, Space.m)
                askField
                    .padding(.top, Theme.assistantAskTop)
                if let note = model.assistantNote {
                    Text(note)
                        .font(TypeScale.caption)
                        .foregroundStyle(palette.muted)
                        .multilineTextAlignment(.center)
                        .padding(.top, Space.s)
                        .transition(.opacity)
                }
                if model.assistantQuestion.isEmpty {
                    planner(page)
                } else {
                    answer
                }
            }
            .frame(maxWidth: Theme.readingColumnWidth)
            .padding(.horizontal, readingMargin)
            .padding(.top, Theme.assistantTopMargin - Theme.chromeControlHeight)
            .padding(.bottom, Theme.readingBottomMargin)
            .frame(maxWidth: .infinity)
            .animation(Motion.gentle(reduceMotion), value: page)
            .animation(Motion.gentle(reduceMotion), value: model.assistantAnswer)
        }
        .scrollIndicators(.never)
        }
        .background(palette.paper)
        .background {
            // ⌘F: ask a question.
            Button("") { asking = true }.keyboardShortcut("f", modifiers: .command).hidden()
        }
        .onAppear { model.loadAssistant() }
    }

    // MARK: The planner

    @ViewBuilder
    private func planner(_ page: Assistant.Page) -> some View {
        section("Today")
        if let progress = model.assistantProgress, progress.total > 0, !(page.today.isEmpty && page.todayItems.isEmpty) {
            Text("Reading \(progress.done) of \(progress.total)…")
                .font(TypeScale.caption)
                .foregroundStyle(palette.muted)
                .padding(.top, Space.s)
                .contentTransition(.numericText())
                .transition(.opacity)
        }
        if page.today.isEmpty && page.todayItems.isEmpty {
            Text(model.assistantProgress.map { "Reading \($0.done) of \($0.total)…" } ?? "Nothing waiting today.")
                .font(Theme.bodySerif(size: bodySize))
                .foregroundStyle(palette.muted)
                .padding(.top, Space.m)
                .transition(.opacity)
        }
        ForEach(page.today) { chapter in
            subheading(chapter.kind.title)
            ContentsParagraph(entries: chapter.entries, count: chapter.entries.count, size: bodySize, palette: palette) {
                model.openAssistantEntry($0)
            }
            .transition(.opacity)
        }
        if !page.todayItems.isEmpty {
            subheading("On the calendar")
            lines(page.todayItems) { $0.hasTime ? $0.when.formatted(date: .omitted, time: .shortened) : "Today" }
        }
        if !page.tomorrow.isEmpty {
            section("Tomorrow")
            lines(page.tomorrow) { $0.hasTime ? $0.when.formatted(date: .omitted, time: .shortened) : "All day" }
                .padding(.top, Space.s)
        }
        if !page.upcoming.isEmpty {
            section("Upcoming")
            lines(page.upcoming) { $0.when.formatted(.dateTime.month(.abbreviated).day()) }
                .padding(.top, Space.s)
        }
    }

    private func section(_ title: String) -> some View {
        AssistantTitle(text: title, size: bodySize * Theme.assistantSectionScale)
            .padding(.top, Theme.assistantSectionTop)
    }

    private func subheading(_ title: String) -> some View {
        AssistantTitle(text: title, size: bodySize * Theme.assistantChapterScale, muted: true)
            .padding(.top, Theme.assistantChapterTop)
            .padding(.bottom, Space.s)
    }

    private func lines(_ items: [Assistant.Line], when: @escaping (Assistant.Line) -> String) -> some View {
        VStack(spacing: Space.xs) {
            ForEach(items) { item in
                ContentsLine(phrase: item.phrase, trailing: when(item), size: bodySize) { model.openAssistantEntry(item.key) }
                    .transition(.opacity)
            }
        }
    }

    // MARK: Asking

    /// The question field: wide, rounded, on the paper (a step lighter on hover), no shadow. ⌘F focuses it;
    /// Return asks; Esc clears and goes back to the planner.
    private var askField: some View {
        AskField(question: $question, focus: $asking, size: bodySize) {
            withAnimation(Motion.flow(reduceMotion)) { model.askAssistant(question) }
        } clear: {
            withAnimation(Motion.flow(reduceMotion)) { question = ""; model.clearAssistantQuestion() }
            asking = false
        }
    }

    @ViewBuilder
    private var answer: some View {
        AssistantTitle(text: "Your question", size: bodySize * Theme.assistantSectionScale)
            .padding(.top, Theme.assistantSectionTop)
        Text(model.assistantQuestion)
            .font(Theme.bodySerif(size: bodySize).italic())
            .foregroundStyle(palette.muted)
            .multilineTextAlignment(.center)
            .padding(.top, Space.m)
        if let answer = model.assistantAnswer {
            Text(answer)
                .font(Theme.bodySerif(size: bodySize))
                .foregroundStyle(palette.fg)
                .lineSpacing(Theme.readingLineSpacing(bodySize))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Space.l)
                .textSelection(.enabled)
                .transition(.opacity)
        } else if model.assistantAsking {
            Text("Reading…").font(Theme.bodySerif(size: bodySize)).foregroundStyle(palette.muted)
                .padding(.top, Space.l)
        }
        if model.assistantResults.isEmpty {
            Text("No emails match.").font(Theme.bodySerif(size: bodySize)).foregroundStyle(palette.muted)
                .padding(.top, Space.l)
        } else {
            subheading("Emails")
            VStack(spacing: Space.xs) {
                ForEach(model.assistantResults, id: \.key) { thread in
                    ContentsLine(phrase: model.assistantDigests[thread.key]?.phrase ?? Assistant.fallbackPhrase(thread),
                                 trailing: thread.date.formatted(.dateTime.month(.abbreviated).day()), size: bodySize) {
                        model.openAssistantEntry(thread.key)
                    }
                }
            }
        }
    }
}

struct AskField: View {
    @Binding var question: String
    var focus: FocusState<Bool>.Binding
    let size: Double
    let ask: () -> Void
    let clear: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "magnifyingglass").font(.system(size: Glyph.regular)).foregroundStyle(palette.muted)
            TextField("", text: $question, prompt: Text("Ask about your mail").font(Theme.bodySerif(size: size)).foregroundStyle(palette.muted))
                .textFieldStyle(.plain)
                .font(Theme.bodySerif(size: size))
                .foregroundStyle(palette.fg)
                .focused(focus)
                .onSubmit(ask)
                .onExitCommand(perform: clear)
            if !question.isEmpty {
                Button(action: clear) { Image(systemName: "xmark").font(.system(size: Glyph.small, weight: .semibold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.muted)
                    .help("Clear (Esc)")
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Space.l)
        .frame(height: Theme.assistantAskHeight)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            .fill(hovering || focus.wrappedValue ? palette.cardHover : palette.card))
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .onTapGesture { focus.wrappedValue = true }
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.gentle(), value: question.isEmpty)
    }
}

/// Spaced small caps in the reading serif, centred.
struct AssistantTitle: View {
    let text: String
    let size: Double
    var muted = false
    @Environment(\.palette) private var palette

    var body: some View {
        Text(text.uppercased())
            .font(Theme.smallCapsSerif(size: size))
            .tracking(size * Theme.smallCapsTracking)
            .foregroundStyle(muted ? palette.muted : palette.fg)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One contents line: the phrase (it opens its email), dotted leaders, the time or date on the right.
struct ContentsLine: View {
    let phrase: String
    let trailing: String
    let size: Double
    let open: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Button(action: open) {
                Text(phrase)
                    .font(Theme.bodySerif(size: size))
                    .foregroundStyle(palette.fg)
                    .underline(hovering, color: palette.muted)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .layoutPriority(1)   // the phrase first; the leaders take what's left
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            LeaderDots()
                .frame(height: Theme.leaderDotSize)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                .frame(minWidth: Theme.leaderMinWidth)
            Text(trailing)
                .font(Theme.bodySerif(size: size).monospacedDigit())
                .foregroundStyle(palette.muted)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A row of small dots, ending flush right (so leaders line up down the page).
struct LeaderDots: View {
    @Environment(\.palette) private var palette

    var body: some View {
        Canvas { context, size in
            let step = Theme.leaderDotSpacing
            var x = size.width - Theme.leaderDotSize
            while x >= 0 {
                context.fill(Path(ellipseIn: CGRect(x: x, y: size.height - Theme.leaderDotSize,
                                                    width: Theme.leaderDotSize, height: Theme.leaderDotSize)),
                             with: .color(palette.muted))
                x -= step
            }
        }
        .accessibilityHidden(true)
    }
}

/// One kind of mail as a justified paragraph: phrases joined by em dashes (each opens its email, with a quiet
/// underline on hover), ending in dotted leaders to the count on the right, like a contents page.
struct ContentsParagraph: NSViewRepresentable {
    let entries: [Assistant.Entry]
    let count: Int
    let size: Double
    let palette: Palette
    let open: (String) -> Void

    func makeNSView(context: Context) -> ContentsTextView {
        let view = ContentsTextView.make()
        return view
    }

    func updateNSView(_ view: ContentsTextView, context: Context) {
        view.onOpen = open
        view.palette = palette
        view.count = "\(count)"
        view.size = size
        let text = Self.text(entries, size: size, palette: palette)
        if view.textStorage?.isEqual(to: text) != true { view.textStorage?.setAttributedString(text) }
        view.linkTextAttributes = [.foregroundColor: NSColor(palette.fg), .cursor: NSCursor.pointingHand]
        view.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ContentsTextView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? Theme.readingColumnWidth
        let text = Self.text(entries, size: size, palette: palette)
        return CGSize(width: width, height: ContentsTextView.height(of: text, width: width, count: "\(count)", size: size))
    }

    static func text(_ entries: [Assistant.Entry], size: Double, palette: Palette) -> NSAttributedString {
        let font = BodySerif.nsFont(size: size) ?? Theme.readingBodyNSFont(size)
        let style = NSMutableParagraphStyle()
        style.alignment = .justified
        style.lineSpacing = Theme.readingLineSpacing(size)
        style.hyphenationFactor = Theme.assistantHyphenation
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(palette.fg), .paragraphStyle: style]
        let text = NSMutableAttributedString()
        for (index, entry) in entries.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: " — ", attributes: base)) }
            var attributes = base
            attributes[.link] = URL(string: "ll-entry:\(index)")
            attributes[.llEntryKey] = entry.key
            text.append(NSAttributedString(string: entry.phrase, attributes: attributes))
        }
        return text
    }
}

extension NSAttributedString.Key {
    /// The thread an Assistant phrase opens.
    static let llEntryKey = NSAttributedString.Key("LLEntryKey")
}

final class ContentsTextView: NSTextView, NSTextViewDelegate {
    var onOpen: ((String) -> Void)?
    var palette: Palette = .make(darkMode: false, warmth: 8)
    var count = ""
    var size: Double = ReaderSettings.defaultBodySize
    private var hovered: NSRange?

    static func make() -> ContentsTextView {
        let view = ContentsTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.delegate = view
        view.focusRingType = .none
        return view
    }

    /// Where the leaders start on the last line, and whether the count needs a line of its own (so it never sits
    /// cramped against the text).
    struct Tail { let leadersFrom: CGFloat; let baseline: CGFloat; let ownLine: Bool }

    static func tail(_ layout: NSLayoutManager, container: NSTextContainer, width: CGFloat, count: String, size: Double) -> Tail {
        layout.ensureLayout(for: container)
        let glyphs = layout.numberOfGlyphs
        guard glyphs > 0 else { return Tail(leadersFrom: 0, baseline: 0, ownLine: false) }
        var range = NSRange()
        let line = layout.lineFragmentUsedRect(forGlyphAt: glyphs - 1, effectiveRange: &range)
        let fragment = layout.lineFragmentRect(forGlyphAt: glyphs - 1, effectiveRange: nil)
        let baseline = fragment.minY + layout.location(forGlyphAt: range.location).y
        let countWidth = countAttributed(count, size: size, color: .black).size().width
        let room = width - line.maxX - countWidth - Theme.leaderGap * 2
        if room >= Theme.leaderMinWidth {
            return Tail(leadersFrom: line.maxX + Theme.leaderGap, baseline: baseline, ownLine: false)
        }
        let lineHeight = fragment.height
        return Tail(leadersFrom: 0, baseline: baseline + lineHeight, ownLine: true)
    }

    static func countAttributed(_ count: String, size: Double, color: NSColor) -> NSAttributedString {
        let font = BodySerif.nsFont(size: size) ?? Theme.readingBodyNSFont(size)
        return NSAttributedString(string: count, attributes: [.font: font, .foregroundColor: color])
    }

    static func height(of text: NSAttributedString, width: CGFloat, count: String, size: Double) -> CGFloat {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height
        let tail = Self.tail(layout, container: container, width: width, count: count, size: size)
        let extra = tail.ownLine ? size * Theme.readingLineHeight : 0
        return ceil(used + extra)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let layoutManager, let textContainer, !count.isEmpty else { return }
        let tail = Self.tail(layoutManager, container: textContainer, width: bounds.width, count: count, size: size)
        let number = Self.countAttributed(count, size: size, color: NSColor(palette.muted))
        let font = BodySerif.nsFont(size: size) ?? Theme.readingBodyNSFont(size)
        let numberWidth = number.size().width
        number.draw(at: NSPoint(x: bounds.width - numberWidth, y: tail.baseline - font.ascender))
        // Dots on the baseline, ending a little before the number, flush right (they line up down the page).
        NSColor(palette.muted).setFill()
        var x = bounds.width - numberWidth - Theme.leaderGap - Theme.leaderDotSize
        while x >= tail.leadersFrom {
            NSBezierPath(ovalIn: NSRect(x: x, y: tail.baseline - Theme.leaderDotSize, width: Theme.leaderDotSize,
                                        height: Theme.leaderDotSize)).fill()
            x -= Theme.leaderDotSpacing
        }
    }

    // MARK: Opening and hover

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let key = textStorage?.attribute(.llEntryKey, at: charIndex, effectiveRange: nil) as? String else { return false }
        onOpen?(key)
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        var range = NSRange()
        let onLink = index < (textStorage?.length ?? 0)
            && textStorage?.attribute(.llEntryKey, at: index, effectiveRange: &range) != nil
        setHovered(onLink ? range : nil)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHovered(nil)
    }

    /// A quiet underline under the phrase the pointer is on.
    private func setHovered(_ range: NSRange?) {
        guard range != hovered, let layoutManager else { return }
        if let old = hovered { layoutManager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: old) }
        if let range {
            layoutManager.addTemporaryAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue,
                                                  .underlineColor: NSColor(palette.muted)], forCharacterRange: range)
        }
        hovered = range
    }
}
