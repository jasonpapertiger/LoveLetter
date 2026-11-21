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
    /// Intervals for Instruments (Points of Interest): each measured phase shows as a named span.
    private static let signposter = OSSignposter(subsystem: "com.papertiger.loveletter", category: .pointsOfInterest)
    static let launchStart = Date()

    /// What `scripts/bench.sh` reads back: headline numbers, plus frame-time and memory series for the charts.
    /// Written as JSON to `-PerfOut <path>`, or to standard output with `-PerfOut stdout` (the app quits when it's done).
    private static var metrics: [String: Double] = [:]
    private static var series: [String: Any] = [:]
    private static var outputPath: String? { UserDefaults.standard.string(forKey: "PerfOut") }

    private static func finish() {
        log.notice("perf done")
        guard let path = outputPath else { return }
        let payload: [String: Any] = ["metrics": metrics, "series": series]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
            // "stdout" prints one line to standard output (the sandbox keeps files inside the app's container).
            if path == "stdout" {
                FileHandle.standardOutput.write(Data("PERFJSON ".utf8) + data + Data("\n".utf8))
            } else {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        }
        // Quit outright: this can run before the app has finished launching, when terminate(_:) is ignored.
        exit(0)
    }

    /// When the process started (before dylibs load, not just App.init), from the kernel.
    private static var processStart: Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }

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
        func report(_ name: String, _ samples: [Double], key: String? = nil) {
            let sorted = samples.sorted()
            guard !sorted.isEmpty else { return }
            let median = sorted[sorted.count / 2], p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
            let slow = sorted.filter { $0 > 16.7 }.count
            if let key {
                metrics["\(key)_median_ms"] = median
                metrics["\(key)_p95_ms"] = p95
                metrics["\(key)_max_ms"] = sorted.last!
                metrics["\(key)_slow_pct"] = Double(slow) / Double(sorted.count) * 100
            }
            log.notice("perf \(name, privacy: .public): median \(String(format: "%.1f", median), privacy: .public) ms, p95 \(String(format: "%.1f", p95), privacy: .public) ms, max \(String(format: "%.1f", sorted.last!), privacy: .public) ms, over 16.7ms \(slow)/\(sorted.count)")
        }

        if UserDefaults.standard.string(forKey: "PerfOnly") == "launch" {
            // Process start to the first drawn frame of the mail window.
            render()
            if let start = processStart { metrics["launch_ms"] = Date().timeIntervalSince(start) * 1000 }
            metrics["launch_after_init_ms"] = Date().timeIntervalSince(launchStart) * 1000
            return finish()
        }
        if UserDefaults.standard.string(forKey: "PerfOnly") == "warmth" {
            model.showThread(MailThread.key(DemoData.personal, "stress-0"))
            settle()
            var samples: [Double] = []
            for step in 0..<600 { samples.append(time { model.setWarmth(Double(step % 25)); render() }) }
            report("warmth only (600 steps)", samples)
            return finish()
        }
        let threadCount = (try? container.mainContext.fetchCount(FetchDescriptor<MailThread>())) ?? 0
        log.notice("perf dataset: \(threadCount) threads")

        // First list frame.
        let first = time { render() }
        metrics["first_frame_ms"] = first
        log.notice("perf first frame: \(String(format: "%.1f", first), privacy: .public) ms render; \(String(format: "%.0f", Date().timeIntervalSince(launchStart) * 1000), privacy: .public) ms since app init")

        // Mailbox switches.
        var switches: [Double] = []
        for mailbox in [Mailbox.unified(labelId: "STARRED"), .unified(labelId: "SENT"), .account(email: DemoData.work, labelId: "INBOX"), .unifiedInbox] {
            switches.append(time { model.select(mailbox); render() })
            settle()
        }
        report("mailbox switch", switches, key: "mailbox_switch")

        // Account switches (the sidebar's picker) and Inbox / Pitches tab switches.
        var accounts: [Double] = []
        for email in [DemoData.work, DemoData.personal, nil, DemoData.work, nil] as [String?] {
            accounts.append(time { model.chooseSidebarAccount(email); render() })
            settle()
        }
        report("account switch", accounts, key: "account_switch")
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
            report("list scroll (300 steps x 45pt)", scrolls, key: "scroll")
            series["scroll_frame_ms"] = scrolls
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
            report("list layout scroll (300 steps x 45pt)", flat, key: "scroll_list_layout")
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
        report("thread open (text)", textOpens, key: "open_text")
        report("thread open (HTML)", htmlOpens, key: "open_html")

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
        report("search keystroke (\(threadCount) threads)", keys, key: "search_key")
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
            report("typing in reply (\(typing.count) chars)", typing, key: "typing")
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
        metrics["huge_html_open_ms"] = hugeOpen
        metrics["long_thread_open_ms"] = longOpen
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
        metrics["memory_mb"] = memory
        log.notice("perf memory: \(String(format: "%.0f", memory), privacy: .public) MB resident")

        // Memory over time while scrolling the whole inbox down and back up, three times. Each pass should end
        // where the last one did; steady growth from pass to pass is a leak.
        settle()
        if let scroll = listScrollView() {
            let interval = signposter.beginInterval("scroll memory")
            var samples: [[Double]] = []
            var passEnds: [Double] = []
            let height = scroll.documentView?.bounds.height ?? 0
            // About 600 steps each way, however long the list is.
            let stride = max(90, height / 600)
            let steps = max(1, Int(height / stride))
            var tick = 0.0
            for _ in 0..<3 {
                for direction in [1, -1] {
                    for step in 0...steps {
                        let y = CGFloat(direction == 1 ? step : steps - step) * stride
                        scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: y))
                        scroll.reflectScrolledClipView(scroll.contentView)
                        render()
                        if step % 20 == 0 { samples.append([tick, footprintMB()]) }
                        tick += 1
                    }
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                passEnds.append(footprintMB())
            }
            signposter.endInterval("scroll memory", interval)
            series["scroll_memory_mb"] = samples
            metrics["scroll_memory_start_mb"] = samples.first?[1] ?? 0
            metrics["scroll_memory_peak_mb"] = samples.map { $0[1] }.max() ?? 0
            // Growth from the end of the first pass to the end of the third (warm caches are already full).
            metrics["scroll_memory_growth_mb"] = (passEnds.last ?? 0) - (passEnds.first ?? 0)
            log.notice("perf scroll memory: passes end at \(passEnds.map { String(format: "%.0f", $0) }.joined(separator: ", "), privacy: .public) MB over \(Int(height)) pt")
            scroll.contentView.setBoundsOrigin(.zero)
        }

        measureAnimations(window: window, host: host, model: model, scrollView: listScrollView())
    }

    /// Frame times during the app's own animations, on screen. A display link timestamps every frame the main
    /// thread delivers while each transition runs; a gap of more than one refresh means dropped frames. (The
    /// window shows briefly while this runs.)
    private static func measureAnimations(window: NSWindow, host: NSView, model: AppModel, scrollView: NSScrollView?) {
        window.setFrameOrigin(NSPoint(x: 40, y: 40))
        window.orderFrontRegardless()
        let recorder = FrameRecorder()
        let link = host.displayLink(target: recorder, selector: #selector(FrameRecorder.tick(_:)))
        link.add(to: .main, forMode: .common)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        var all: [String: Any] = [:]
        func measure(_ name: String, seconds: Double = 0.9, _ change: () -> Void) {
            let interval = signposter.beginInterval("animation", "\(name, privacy: .public)")
            recorder.start()
            change()
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
            let gaps = recorder.stop()
            signposter.endInterval("animation", interval)
            let refresh = recorder.refresh
            let dropped = gaps.reduce(0) { $0 + max(0, Int(($1 / refresh).rounded()) - 1) }
            let delivered = gaps.count
            all[name] = ["frame_ms": gaps.map { $0 * 1000 }, "dropped": dropped, "refresh_ms": refresh * 1000]
            let fps = delivered > 0 ? Double(delivered) / max(gaps.reduce(0, +), 0.001) : 0
            let key = name.lowercased().replacingOccurrences(of: " ", with: "_")
            metrics["anim_\(key)_dropped"] = Double(dropped)
            metrics["anim_\(key)_fps"] = fps
            log.notice("perf animation \(name, privacy: .public): \(delivered) frames, \(dropped) dropped, \(String(format: "%.0f", fps), privacy: .public) fps")
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        func animated(_ change: () -> Void) { withAnimation(Motion.flow(false)) { change() } }

        model.select(.unifiedInbox)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        measure("Open email") { animated { model.showThread(MailThread.key(DemoData.personal, "stress-0")) } }
        measure("Switch email") { animated { model.showThread(MailThread.key(DemoData.work, "stress-1")) } }
        measure("Open HTML email") { animated { model.showThread(MailThread.key(DemoData.personal, "stress-12")) } }
        measure("Close email") { animated { model.closeThread() } }
        measure("Switch mailbox") { animated { model.select(.unified(labelId: "STARRED")) } }
        measure("Back to Inbox") { animated { model.select(.unifiedInbox) } }
        measure("Hide sidebar") { animated { model.toggleSidebar() } }
        measure("Show sidebar") { animated { model.toggleSidebar() } }
        measure("Open settings") { animated { model.openSettings() } }
        measure("Close settings") { animated { model.closePanel() } }
        if let scrollView {
            // A smooth one-second scroll down the inbox, as a trackpad flick would.
            measure("Inbox scroll", seconds: 1.3) {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 1.0
                    scrollView.contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: 6000))
                }
            }
        }
        series["animations"] = all
        link.invalidate()
        window.orderOut(nil)
        finish()
    }

    /// Timestamps the frames a display link delivers.
    private final class FrameRecorder: NSObject {
        private var last: CFTimeInterval?
        private var gaps: [Double] = []
        private var recording = false
        private(set) var refresh: Double = 1.0 / 60

        @objc func tick(_ link: CADisplayLink) {
            let duration = link.targetTimestamp - link.timestamp
            if duration > 0.002 { refresh = duration }
            guard recording else { return }
            let now = link.timestamp
            if let last { gaps.append(now - last) }
            last = now
        }
        func start() { gaps = []; last = nil; recording = true }
        func stop() -> [Double] { recording = false; return gaps }
    }

    /// Memory the system charges the app for (what Activity Monitor shows), in MB.
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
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
