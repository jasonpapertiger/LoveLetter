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
