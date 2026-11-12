#if DEBUG
import AppKit
import OSLog
import SwiftUI

/// Debug-only: launch with `-LayoutProbe YES` to lay out a demo thread offscreen at 1440x800 and log where
/// each message body lands, to check widths and overlaps without driving the UI.
enum LayoutProbe {
    private static let log = Logger(subsystem: "com.papertiger.loveletter", category: "LayoutProbe")

    @MainActor
    static func runIfRequested() {
        guard UserDefaults.standard.bool(forKey: "LayoutProbe") else { return }
        let lastDate = Date()
        let messages = DemoData.messages(threadId: "demo-1", lastDate: lastDate)
        let thread = OpenThread(key: "probe", subject: "Sunday dinner?", messages: messages, isLoading: false)
        for size in [17.0, 24.0] {
            let root = ReadingColumn(thread: thread, bodySize: size)
                .environment(\.palette, .make(darkMode: false, warmth: 8))
                .frame(width: 1440 - Theme.sidebarWidth - Theme.listWidth - 2 * Theme.paneGutter, height: 800)
            let host = NSHostingView(rootView: root)
            host.frame = NSRect(x: 0, y: 0, width: 1440 - Theme.sidebarWidth - Theme.listWidth - 2 * Theme.paneGutter, height: 800)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            var bodies: [NSTextView] = []
            func walk(_ view: NSView) {
                if let text = view as? NSTextView { bodies.append(text) }
                view.subviews.forEach(walk)
            }
            walk(host)
            // Subject: compare glyph ink to its line box (fixed 1.2x line height must not clip ascenders).
            if let subject = bodies.first, let lm = subject.layoutManager, let tc = subject.textContainer {
                let glyphs = lm.glyphRange(for: tc)
                let ink = lm.boundingRect(forGlyphRange: glyphs, in: tc)
                let fragment = lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
                log.notice("size \(Int(size)) subject line \(NSStringFromRect(fragment), privacy: .public) ink \(NSStringFromRect(ink), privacy: .public)")
            }
            // One selection at a time: select in the first body, then in the second.
            if size == 17, bodies.count >= 3 {
                let a = bodies[1], b = bodies[2]
                a.setSelectedRange(NSRange(location: 0, length: 20))
                let aBefore = a.selectedRange()
                b.setSelectedRange(NSRange(location: 5, length: 10))
                let colors = [a, b].map { ($0.selectedTextAttributes[.backgroundColor] as? NSColor)?.usingColorSpace(.sRGB) }
                    .map { c in c.map { String(format: "#%02X%02X%02X", Int($0.redComponent * 255), Int($0.greenComponent * 255), Int($0.blueComponent * 255)) } ?? "nil" }
                let highlighter = ((a.layoutManager as? HighlighterLayoutManager)?.highlight.usingColorSpace(.sRGB)).map {
                    String(format: "#%02X%02X%02X", Int($0.redComponent * 255), Int($0.greenComponent * 255), Int($0.blueComponent * 255)) } ?? "nil"
                log.notice("selection: A after selecting A \(NSStringFromRange(aBefore), privacy: .public); after selecting B -> A \(NSStringFromRange(a.selectedRange()), privacy: .public), B \(NSStringFromRange(b.selectedRange()), privacy: .public); selectedTextAttributes bg \(colors.joined(separator: ","), privacy: .public); inactive highlighter \(highlighter, privacy: .public)")
            }
            var previousBottom: CGFloat = -1
            for (index, text) in bodies.enumerated() {
                let frame = text.convert(text.bounds, to: text.enclosingScrollView?.documentView ?? host)
                let used = text.layoutManager.flatMap { lm in text.textContainer.map { lm.usedRect(for: $0) } } ?? .zero
                let containerWidth = text.textContainer?.containerSize.width ?? -1
                let overlaps = previousBottom >= 0 && frame.minY < previousBottom
                log.notice("size \(Int(size)) body \(index): frame \(NSStringFromRect(frame), privacy: .public) container width \(containerWidth) used height \(used.height) overflow \(used.height > frame.height + 0.5) overlapsPrevious \(overlaps)")
                previousBottom = frame.maxY
            }
        }
    }
}
#endif
