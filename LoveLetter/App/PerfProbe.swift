#if PERF
import AppKit
import QuartzCore
import OSLog
import SwiftData
import SwiftUI

/// Performance measurements on the stress dataset, run offscreen. Build with SWIFT_ACTIVE_COMPILATION_CONDITIONS=PERF
/// (Release) and launch with `-StressDemo 5000 -PerfProbe YES`. Each step forces layout and a real draw
/// (layout, display and a Core Animation commit) and logs median / p95 / max milliseconds and how many steps took longer than a frame.
@MainActor
enum PerfProbe {
    private static let log = Logger(subsystem: "com.papertiger.loveletter", category: "Perf")
    static let launchStart = Date()

    static func runIfRequested(container: ModelContainer, model: AppModel) {
        guard UserDefaults.standard.bool(forKey: "PerfProbe") else { return }
        DispatchQueue.main.async { run(container: container, model: model) }
    }

    private static func run(container: ModelContainer, model: AppModel) {
        let host = NSHostingView(rootView: ProbeRoot(model: model).modelContainer(container))
        host.frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host

        // The app's own main-thread work for one update: SwiftUI/AppKit layout, drawing of AppKit views that draw
        // themselves, and the Core Animation commit. (Rasterizing happens off the main thread in the real app, so
        // it isn't counted.)
        func render() {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            CATransaction.flush()
        }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)); render() }
        func time(_ block: () -> Void) -> Double {
            let start = CFAbsoluteTimeGetCurrent()
            block()
            return (CFAbsoluteTimeGetCurrent() - start) * 1000
        }
        func report(_ name: String, _ samples: [Double]) {
            let sorted = samples.sorted()
            guard !sorted.isEmpty else { return }
            let median = sorted[sorted.count / 2], p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
            let slow = sorted.filter { $0 > 16.7 }.count
            log.notice("perf \(name, privacy: .public): median \(String(format: "%.1f", median), privacy: .public) ms, p95 \(String(format: "%.1f", p95), privacy: .public) ms, max \(String(format: "%.1f", sorted.last!), privacy: .public) ms, over 16.7ms \(slow)/\(sorted.count)")
        }

        if UserDefaults.standard.string(forKey: "PerfOnly") == "warmth" {
            model.showThread(MailThread.key(DemoData.personal, "stress-0"))
            settle()
            var samples: [Double] = []
            for step in 0..<600 { samples.append(time { model.setWarmth(Double(step % 25)); render() }) }
            report("warmth only (600 steps)", samples)
            log.notice("perf done")
            return
        }
        let threadCount = (try? container.mainContext.fetchCount(FetchDescriptor<MailThread>())) ?? 0
        log.notice("perf dataset: \(threadCount) threads")

        // First list frame.
        let first = time { render() }
        log.notice("perf first frame: \(String(format: "%.1f", first), privacy: .public) ms render; \(String(format: "%.0f", Date().timeIntervalSince(launchStart) * 1000), privacy: .public) ms since app init")

        // Mailbox switches.
        var switches: [Double] = []
        for mailbox in [Mailbox.unified(labelId: "STARRED"), .unified(labelId: "SENT"), .account(email: DemoData.work, labelId: "INBOX"), .unifiedInbox] {
            switches.append(time { model.select(mailbox); render() })
            settle()
        }
        report("mailbox switch", switches)

        // Account switches (the sidebar's picker) and Inbox / Pitches tab switches.
        var accounts: [Double] = []
        for email in [DemoData.work, DemoData.personal, nil, DemoData.work, nil] as [String?] {
            accounts.append(time { model.chooseSidebarAccount(email); render() })
            settle()
        }
        report("account switch", accounts)
        var tabs: [Double] = []
        for tab in [LabelCatalog.pitches, "INBOX", LabelCatalog.pitches, "INBOX"] {
            tabs.append(time { model.switchInboxTab(to: tab); render() })
            settle()
        }
        report("inbox/pitches tab", tabs)

        // Scrolling the unified inbox.
        settle()
        var scrolls: [Double] = []
        func listScrollView() -> NSScrollView? {
            var found: [NSScrollView] = []
            func walk(_ view: NSView) { if let s = view as? NSScrollView { found.append(s) }; view.subviews.forEach(walk) }
            walk(host)
            // The thread list is the scroll view whose frame starts after the sidebar.
            return found.first { $0.convert($0.bounds, to: host).minX > 200 && $0.convert($0.bounds, to: host).minX < 400 }
        }
        if let scroll = listScrollView() {
            for step in 1...300 {
                scrolls.append(time {
                    scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: CGFloat(step) * 45))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    render()
                })
            }
            report("list scroll (300 steps x 45pt)", scrolls)
            scroll.contentView.setBoundsOrigin(.zero)
        } else {
            log.notice("perf list scroll: no scroll view found")
        }
        settle()

        // List layout: the first frame and scrolling.
        model.layout = .list
        settle()
        if let scroll = listScrollView() {
            var flat: [Double] = []
            for step in 1...300 {
                flat.append(time {
                    scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: CGFloat(step) * 45))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    render()
                })
            }
            report("list layout scroll (300 steps x 45pt)", flat)
            scroll.contentView.setBoundsOrigin(.zero)
        }
        model.layout = .sideBySide
        settle()

        // Opening threads: text and HTML.
        var textOpens: [Double] = [], htmlOpens: [Double] = []
        for index in 0..<12 {
            let id = "stress-\(index)"
            let account = index % 2 == 0 ? DemoData.personal : DemoData.work
            let isHTML = [12, 13].contains(index % 14)
            let ms = time { model.showThread(MailThread.key(account, id)); render() }
            if isHTML { htmlOpens.append(ms) } else { textOpens.append(ms) }
            settle()
        }
        for id in ["stress-12", "stress-13", "stress-26", "stress-27"] {
            let account = (Int(id.dropFirst(7)) ?? 0) % 2 == 0 ? DemoData.personal : DemoData.work
            htmlOpens.append(time { model.showThread(MailThread.key(account, id)); render() })
            settle()
        }
        report("thread open (text)", textOpens)
        report("thread open (HTML)", htmlOpens)

        // Slider drags: warmth 0...24 and text size 14...26 (re-renders the window each step).
        model.showThread(MailThread.key(DemoData.personal, "stress-0"))
        settle()
        var warmth: [Double] = []
        for value in stride(from: 0.0, through: 24, by: 1) { warmth.append(time { model.setWarmth(value); render() }) }
        report("warmth drag (25 steps)", warmth)
        var sizes: [Double] = []
        for value in stride(from: 14.0, through: 26, by: 1) { sizes.append(time { model.setTextSize(value); render() }) }
        report("text size drag (13 steps)", sizes)
        model.setWarmth(8); model.setTextSize(17)
        settle()

        // The filter alone (no UI), to separate matching from list rendering.
        let all = (try? container.mainContext.fetch(FetchDescriptor<MailThread>())) ?? []
        let snapshot = SearchSnapshot()
        func filter(_ query: String) {
            _ = snapshot.matches(all, dataVersion: 0, matcher: SearchMatcher(query), remote: [])
        }
        let coldMs = time { filter("lisbon") }
        let warmMs = time { filter("lisbo") }
        let readMs = time { for thread in all { _ = (thread.key, thread.subject, thread.participants, thread.snippet, thread.lastDate) } }
        log.notice("perf search filter only: cold \(String(format: "%.1f", coldMs), privacy: .public) ms, warm \(String(format: "%.1f", warmMs), privacy: .public) ms, just reading 5 fields \(String(format: "%.1f", readMs), privacy: .public) ms, \(all.count) threads")

        // Search keystrokes over every thread.
        model.openSearch()
        var keys: [Double] = []
        var query = ""
        for character in "lisbon march" {
            query.append(character)
            keys.append(time { model.setSearchQuery(query, immediately: true); render() })
        }
        report("search keystroke (\(threadCount) threads)", keys)
        model.closeSearch()
        settle()

        // Typing in a reply.
        model.startComposer(.reply)
        settle()
        var typing: [Double] = []
        var editor: ComposerTextView?
        func walk(_ view: NSView) { if let e = view as? ComposerTextView { editor = e }; view.subviews.forEach(walk) }
        walk(host)
        if let editor {
            window.makeFirstResponder(editor)
            let sentence = "The quick brown fox writes a long and thoughtful reply about margins and paper. "
            for character in String(repeating: sentence, count: 4) {
                typing.append(time { editor.insertText(String(character), replacementRange: editor.selectedRange()); render() })
            }
            report("typing in reply (\(typing.count) chars)", typing)
        } else {
            log.notice("perf typing: no editor found")
        }
        model.discardComposer()

        // Edge cases: a 50-message thread (emoji/RTL, long words), and a ~600 KB HTML email.
        let long = (0..<50).map { i in
            ThreadMessage(id: "long-\(i)", from: i % 2 == 0 ? "Mara Ellison \u{1F33F}" : "\u{0645}\u{0631}\u{064A}\u{0645}", to: "me",
                          date: Date().addingTimeInterval(Double(i - 50) * 3600),
                          bodyText: String(repeating: "A long paragraph with emoji \u{1F370} and \u{0627}\u{0644}\u{0639}\u{0631}\u{0628}\u{064A}\u{0629} text and Supercalifragilisticexpialidociouslylongwordwithoutbreaks. ", count: 6 + i % 5)
                            + "\n\nSecond paragraph.")
        }
        let longOpen = time { model.debugOpen(key: "long", subject: String(repeating: "Very long subject ", count: 12), messages: long); render() }
        settle()
        log.notice("perf edge 50-message thread: open \(String(format: "%.1f", longOpen), privacy: .public) ms")
        let rows = String(repeating: "<tr><td>Item with a long description</td><td align='right'>$1.00</td></tr>", count: 6000)
        let huge = "<html><body><h1>Big</h1><table>\(rows)</table><img src='https://x.com/a.png'></body></html>"
        let sanitizeMs = time { _ = HTMLSanitizer.prepared(huge) }
        let hugeOpen = time {
            model.debugOpen(key: "huge", subject: "Huge", messages: [ThreadMessage(id: "huge", from: "Big Shop", to: "me", date: Date(),
                                                                                    bodyText: "Big", bodyHTML: huge)])
            render()
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        log.notice("perf edge \(huge.utf8.count / 1024) KB HTML: sanitize \(String(format: "%.1f", sanitizeMs), privacy: .public) ms, open \(String(format: "%.1f", hugeOpen), privacy: .public) ms")
        model.closeThread()
        settle()

        // Memory while opening many threads (text and HTML), twice over the same set.
        let beforeOpens = residentMemoryMB()
        for round in 0..<2 {
            for index in 0..<40 {
                let account = index % 2 == 0 ? DemoData.personal : DemoData.work
                model.showThread(MailThread.key(account, "stress-\(index)"))
                render()
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            }
            // Let the thread crossfades finish (removed views live until their transition ends).
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            settle()
            log.notice("perf memory after opening 40 threads (round \(round + 1)): \(String(format: "%.0f", residentMemoryMB()), privacy: .public) MB (started at \(String(format: "%.0f", beforeOpens), privacy: .public) MB)")
        }
        model.closeThread()

        let memory = residentMemoryMB()
        log.notice("perf memory: \(String(format: "%.0f", memory), privacy: .public) MB resident")
        log.notice("perf done")
    }

    /// MailView with the palette following the model, as RootView does.
    private struct ProbeRoot: View {
        let model: AppModel
        var body: some View {
            MailView()
                .environment(model)
                .environment(\.palette, model.reader.palette)
                .background(model.reader.palette.bg)
        }
    }

    private static func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }
}
#endif
