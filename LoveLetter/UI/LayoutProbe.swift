#if DEBUG
import AppKit
import OSLog
import SwiftData
import SwiftUI
import WebKit

/// Debug-only: launch with `-RenderScreens YES` to render the window offscreen (settings, conversations, HTML mail,
/// layouts; light and dark) to PNGs in the app's temporary folder, and log column and HTML frames.
enum LayoutProbe {
    private static let log = Logger(subsystem: "com.papertiger.loveletter", category: "LayoutProbe")

    /// Last laid-out frame of each tagged view (window coordinates).
    @MainActor static var frames: [String: CGRect] = [:]

    /// Records a text's first baseline in window space (as frames[name].minY).
    struct BaselineLogger: ViewModifier {
        let name: String
        func body(content: Content) -> some View {
            content.overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                Color.clear.frame(width: 0, height: 0)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in
                        MainActor.assumeIsolated { LayoutProbe.frames[name] = CGRect(x: 0, y: y, width: 0, height: 0) }
                    }
            }
        }
    }

    struct FrameLogger: ViewModifier {
        let name: String
        func body(content: Content) -> some View {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                MainActor.assumeIsolated { LayoutProbe.frames[name] = frame }
            }
        }
    }

    /// Renders the whole window offscreen with Settings open on each section, light (warmth 8) and dark, to PNGs.
    @MainActor
    private static func renderSettingsScreens() {
        let directory = URL(fileURLWithPath: CommandLine.arguments.first.map { _ in
            UserDefaults.standard.string(forKey: "ScreensDir") ?? NSTemporaryDirectory() } ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for dark in [false, true] {
            guard let container = try? ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                                      configurations: ModelConfiguration(isStoredInMemoryOnly: true)) else { return }
            let model = AppModel(container: container)
            let palette = Palette.make(darkMode: dark, warmth: 8)
            let wasCollapsed = model.isSidebarCollapsed
            if wasCollapsed { model.toggleSidebar() }
            let host = NSHostingView(rootView: MailView()
                .environment(model)
                .modelContainer(container)
                .environment(\.palette, palette)
                .background(palette.bg)
                .environment(\.colorScheme, palette.colorScheme))
            let size = NSSize(width: 1100, height: 720)
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            model.showThread(MailThread.key(DemoData.personal, "demo-1"))
            let savedSection = model.settingsSection
            for section in AppModel.SettingsSection.allCases {
                model.openSettings(section)
                for _ in 0..<3 {
                    host.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                }
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = directory.appendingPathComponent("settings-\(section.rawValue)-\(dark ? "dark" : "light").png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                log.notice("screen \(url.path, privacy: .public) panel \(NSStringFromRect(frames["settingsPanel"] ?? .null), privacy: .public)")
            }
            model.closePanel()
            model.settingsSection = savedSection
            func shot(_ name: String) {
                for _ in 0..<4 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    let url = directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                    log.notice("screen \(url.path, privacy: .public)")
                }
            }
            // Paper grain at a few strengths, with 4x crops of the reading text and a list card.
            let savedTexture = model.reader.paperTexture
            model.showThread(MailThread.key(DemoData.personal, "demo-1"))
            for strength in (dark ? [3.0] : [0.0, 3, 6]) {
                model.setPaperTexture(strength)
                for _ in 0..<3 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                let name = "paper-\(Int(strength))-\(dark ? "dark" : "light")"
                try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
                let scale = CGFloat(rep.pixelsWide) / host.bounds.width
                for (label, rect) in [("text", CGRect(x: 640, y: 420, width: 180, height: 90)),
                                      ("card", CGRect(x: 230, y: 70, width: 180, height: 90))] {
                    let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
                    guard let full = rep.cgImage, let cropped = full.cropping(to: pixels) else { continue }
                    let zoomed = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width * 2), pixelsHigh: Int(pixels.height * 2),
                                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: zoomed)
                    NSGraphicsContext.current?.imageInterpolation = .none
                    NSImage(cgImage: cropped, size: pixels.size)
                        .draw(in: NSRect(x: 0, y: 0, width: pixels.width * 2, height: pixels.height * 2))
                    NSGraphicsContext.restoreGraphicsState()
                    try? zoomed.representation(using: .png, properties: [:])?
                        .write(to: directory.appendingPathComponent("\(name)-\(label)-4x.png"))
                }
                log.notice("screen \(name, privacy: .public)")
            }
            model.setPaperTexture(savedTexture)
            model.showThread(MailThread.key(DemoData.personal, "demo-1"))
            shot("conversation-collapsed")
            model.startComposer(.reply)
            model.setComposerBody(RichText(runs: [.init(text: "Rye it is. See you at five.")]))
            shot("composer")
            model.discardComposer()
            model.showThread(MailThread.key(DemoData.work, "demo-4"))
            if let first = model.openThread?.messages.first(where: { !$0.ccContacts.isEmpty }) {
                model.setExpanded(first.id, true)
                model.toggleDetails(first.id)
            }
            shot("message-details")
            model.showThread(MailThread.key(DemoData.personal, "demo-21"))
            for _ in 0..<6 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
            shot("reply-html")
            let savedLayout = model.layout
            model.layout = .list
            model.closeThread()
            model.showThread(MailThread.key(DemoData.personal, "demo-16"))
            shot("layout-list")
            model.openFromList(MailThread.key(DemoData.personal, "demo-16"))
            shot("layout-list-open")
            model.backToList()
            model.layout = savedLayout
            // The same email at three window widths (the list narrows, then the sidebar steps aside).
            for width: CGFloat in [1440, 1000, PaneLayout.windowMin] {
                window.setContentSize(NSSize(width: width, height: size.height))
                host.frame = NSRect(origin: .zero, size: NSSize(width: width, height: size.height))
                model.showThread(MailThread.key(DemoData.personal, "demo-4"))
                model.showThread(MailThread.key(DemoData.personal, "demo-1"))
                shot("width-\(Int(width))")
            }
            window.setContentSize(size)
            host.frame = NSRect(origin: .zero, size: size)
            model.showThread(MailThread.key(DemoData.personal, "demo-15"))
            shot("conversation-long")
            if let messages = model.openThread?.messages {
                model.revealEarlier(messages[1].id)
                model.setExpanded(messages[2].id, true)
                model.setExpanded(messages[8].id, true)
                model.moveConversationFocus(by: 0)
            }
            shot("conversation-partly-expanded")
            model.showThread(MailThread.key(DemoData.work, "demo-4"))
            for _ in 0..<4 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = directory.appendingPathComponent("attachments-\(dark ? "dark" : "light").png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                log.notice("screen \(url.path, privacy: .public)")
            }
            for id in ["demo-13", "demo-14", "demo-16", "demo-17", "demo-21", "demo-22", "demo-23"] {
                model.showThread(MailThread.key(DemoData.personal, id))
                for _ in 0..<6 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }
                let htmlFrames = frames.filter { $0.key.hasPrefix("html-") }.map { NSStringFromRect($0.value) }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    let url = directory.appendingPathComponent("html-\(id)-\(dark ? "dark" : "light").png")
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                    log.notice("screen \(url.path, privacy: .public) html frames \(htmlFrames.joined(separator: " "), privacy: .public)")
                }
                // The web content renders out of process; snapshot it directly as well.
                var webViews: [WKWebView] = []
                func walk(_ view: NSView) { if let web = view as? WKWebView { webViews.append(web) }; view.subviews.forEach(walk) }
                walk(host)
                for (index, web) in webViews.enumerated() {
                    let done = DispatchSemaphore(value: 0)
                    var image: NSImage?
                    web.takeSnapshot(with: nil) { snapshot, _ in image = snapshot; done.signal() }
                    let deadline = Date().addingTimeInterval(3)
                    while image == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
                    if let tiff = image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                       let png = bitmap.representation(using: .png, properties: [:]) {
                        let url = directory.appendingPathComponent("html-\(id)-web\(index)-\(dark ? "dark" : "light").png")
                        try? png.write(to: url)
                        log.notice("screen \(url.path, privacy: .public) web size \(NSStringFromSize(image?.size ?? .zero), privacy: .public)")
                    }
                }
            }
            for query in ["lisbon", "zzz"] {
                model.openSearch()
                model.setSearchQuery(query)
                for _ in 0..<3 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    let url = directory.appendingPathComponent("search-\(query == "zzz" ? "empty" : "results")-\(dark ? "dark" : "light").png")
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                    log.notice("screen \(url.path, privacy: .public)")
                }
                model.closeSearch()
            }
            model.startNewMessage()
            model.setComposerRecipients(to: "Lena Fischer <lena@example.com>")
            model.setComposerSubject("Type specimens, round two")
            for _ in 0..<3 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = directory.appendingPathComponent("new-message-\(dark ? "dark" : "light").png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                log.notice("screen \(url.path, privacy: .public)")
            }
            model.discardComposer()
            if wasCollapsed { model.toggleSidebar() }
        }
    }

    @MainActor
    static func runIfRequested() {
        if UserDefaults.standard.bool(forKey: "RenderScreens") { renderSettingsScreens() }
        if UserDefaults.standard.bool(forKey: "ProbeImages") { probeImages() }
    }

    /// Loads a made-up email with one https and one http image, images allowed, through the same rules and document
    /// as the app, and logs whether each image actually loaded (natural size).
    @MainActor
    private static func probeImages() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = HTMLWebView.dataStore
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        let html = """
        <p>Probe</p><img id="https" src="https://www.google.com/images/branding/googlelogo/2x/googlelogo_color_272x92dp.png" width="272" height="92">
        <img id="http" src="http://www.google.com/images/branding/googlelogo/1x/googlelogo_color_272x92dp.png" width="16" height="16">
        """
        let document = Theme.htmlDocument(HTMLSanitizer.sanitize(html), reader: false, imagesAllowed: true,
                                          variables: Theme.htmlVariables(palette: .make(darkMode: false, warmth: 8), size: 17))
        Task { @MainActor in
            let rules = await HTMLRules.shared.lists(imagesAllowed: true)
            log.notice("images probe: \(rules.count) rule lists")
            rules.forEach(web.configuration.userContentController.add)
            web.loadHTMLString(document, baseURL: nil)
            try? await Task.sleep(for: .seconds(6))
            let value = try? await web.evaluateJavaScript(
                "[document.getElementById('https').naturalWidth, document.getElementById('http').naturalWidth, document.images.length]")
            log.notice("images probe: https/http natural widths, count = \(String(describing: value), privacy: .public)")
        }
        objc_setAssociatedObject(NSApp as Any, "probeWeb", web, .OBJC_ASSOCIATION_RETAIN)
    }
}
#endif
