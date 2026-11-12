#if DEBUG
import AppKit
import OSLog
import SwiftData
import SwiftUI
import WebKit

/// Debug-only: launch with `-LayoutProbe YES` to lay out a demo thread offscreen at 1440x800 and log where
/// each message body lands, to check widths and overlaps without driving the UI.
enum LayoutProbe {
    private static let log = Logger(subsystem: "com.papertiger.loveletter", category: "LayoutProbe")

    /// Last laid-out frame of each tagged view (window coordinates).
    @MainActor static var frames: [String: CGRect] = [:]

    struct FrameLogger: ViewModifier {
        let name: String
        func body(content: Content) -> some View {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                MainActor.assumeIsolated { LayoutProbe.frames[name] = frame }
            }
        }
    }

    /// Lays out the whole mail window with the sidebar open, then collapsed, and logs the column frames.
    @MainActor
    private static func probeSidebar() {
        guard let container = try? ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)) else { return }
        let model = AppModel(container: container)
        let initiallyCollapsed = model.isSidebarCollapsed
        if initiallyCollapsed { model.toggleSidebar() }
        let host = NSHostingView(rootView: MailView()
            .environment(model)
            .modelContainer(container)
            .environment(\.palette, .make(darkMode: false, warmth: 8)))
        host.frame = NSRect(x: 0, y: 0, width: 1440, height: 800)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = host
        for state in ["open", "collapsed"] {
            if state == "collapsed" { model.toggleSidebar() }
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            host.layoutSubtreeIfNeeded()
            let line = ["sidebar", "list", "reading"].map { "\($0) \(frames[$0].map { NSStringFromRect($0) } ?? "nil")" }
                .joined(separator: "; ")
            log.notice("sidebar \(state, privacy: .public): \(line, privacy: .public)")
        }
        // Panels at the minimum window size: both must sit fully inside 900x560.
        if model.isSidebarCollapsed { model.toggleSidebar() }
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 560)
        window.setContentSize(host.frame.size)
        model.togglePanel(.reader)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        log.notice("panel readerPanel at 900x560: \(NSStringFromRect(frames["readerPanel"] ?? .null), privacy: .public) inside window \(NSRect(x: 0, y: 0, width: 900, height: 560).contains(frames["readerPanel"] ?? .null))")
        model.closePanel()
        let savedSection = model.settingsSection
        for size in [NSSize(width: 900, height: 560), NSSize(width: 1440, height: 900)] {
            host.frame = NSRect(origin: .zero, size: size)
            window.setContentSize(size)
            for section in AppModel.SettingsSection.allCases {
                model.openSettings(section)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.35))
                let panel = frames["settingsPanel"] ?? .null
                let content = frames["settingsContent"] ?? .null
                log.notice("settings center \(Int(size.width))x\(Int(size.height)): panel midX \(panel.midX) reading midX \(frames["reading"]?.midX ?? -1)")
                log.notice("settings \(Int(size.width))x\(Int(size.height)) \(section.rawValue, privacy: .public): panel \(NSStringFromRect(panel), privacy: .public) inside \(NSRect(origin: .zero, size: size).contains(panel)) content \(NSStringFromRect(content), privacy: .public) fits \(panel.contains(content))")
            }
            model.closePanel()
        }
        model.settingsSection = savedSection
        if initiallyCollapsed != model.isSidebarCollapsed { model.toggleSidebar() } // restore the saved state

        // Composer: open a 3-message demo thread, start a reply, check it sits below the last message.
        // The window is short enough that the pane has to scroll to the composer.
        host.frame = NSRect(x: 0, y: 0, width: 1440, height: 800)
        window.setContentSize(host.frame.size)
        model.showThread(MailThread.key(DemoData.personal, "demo-1"))
        for mode in [Composer.Mode.reply, .replyAll, .forward] {
            frames["composer"] = nil
            model.startComposer(mode)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))
            host.layoutSubtreeIfNeeded()
            let count = model.openThread?.messages.count ?? 0
            let last = frames["message-\(count - 1)"] ?? .null
            let composer = frames["composer"] ?? .null
            let footer = frames["composerFooter"] ?? .null
            log.notice("composer \(mode.rawValue, privacy: .public): action row bottom \(footer.maxY) -> \(800 - footer.maxY)pt above the window bottom")
            log.notice("composer \(mode.rawValue, privacy: .public): last message \(NSStringFromRect(last), privacy: .public) composer \(NSStringFromRect(composer), privacy: .public) below \(composer.minY >= last.maxY) to \(model.composer?.recipientSummary ?? "-", privacy: .public) subject \(model.composer?.subject ?? "-", privacy: .public)")
            if mode == .forward {
                var fields: [PlainTextField.Field] = []
                func walk(_ view: NSView) {
                    if let field = view as? PlainTextField.Field { fields.append(field) }
                    view.subviews.forEach(walk)
                }
                walk(host)
                let editor = window.firstResponder as? NSTextView
                let focused = fields.firstIndex { editor?.delegate === $0 }
                log.notice("forward focus: \(fields.count) fields, focused index \(focused.map(String.init) ?? "none", privacy: .public) (0 = To), caret \((editor?.insertionPointColor.usingColorSpace(.sRGB)).map { String(format: "#%02X%02X%02X", Int($0.redComponent*255), Int($0.greenComponent*255), Int($0.blueComponent*255)) } ?? "-", privacy: .public)")
            }
            model.discardComposer()
        }

        // Triage on demo data: archive, undo, delete, star, unread; inbox unread count follows.
        let context = container.mainContext
        func thread(_ id: String) -> MailThread? {
            let key = MailThread.key(DemoData.personal, id)
            return try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first
        }
        func inboxUnread() -> Int {
            let key = MailLabel.key(DemoData.personal, "INBOX")
            return (try? context.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == key })).first?.unreadCount) ?? -1
        }
        if let lisbon = thread("demo-5") {
            let key = lisbon.key
            log.notice("triage start: \(lisbon.labelTokens, privacy: .public) inbox unread \(inboxUnread())")
            model.triage(.archive, key, next: nil)
            log.notice("triage archived: \(lisbon.labelTokens, privacy: .public) inbox unread \(inboxUnread()) pending \(model.pendingTriage != nil)")
            model.undoTriage()
            log.notice("triage undo: \(lisbon.labelTokens, privacy: .public) inbox unread \(inboxUnread()) pending \(model.pendingTriage != nil)")
            model.triage(.delete, key, next: nil)
            log.notice("triage deleted: \(lisbon.labelTokens, privacy: .public) inbox unread \(inboxUnread())")
            model.undoTriage()
            model.toggleStar(key)
            log.notice("triage star toggled: starred \(lisbon.isStarred)")
            model.toggleStar(key)
            model.toggleUnread(key)
            log.notice("triage unread toggled: unread \(lisbon.isUnread) inbox unread \(inboxUnread())")
            model.toggleUnread(key)
            log.notice("triage restored: \(lisbon.labelTokens, privacy: .public) inbox unread \(inboxUnread())")
        }

        // New message: draft card in Drafts, then send -> Sent after the undo window.
        model.startNewMessage()
        model.setComposerRecipients(to: "Lena Fischer <lena@example.com>")
        model.setComposerSubject("Type specimens, round two")
        model.setComposerBody(RichText(runs: [.init(text: "Could you send the italic at 17 as well?")]))
        model.collapseComposer()
        let draftCards = ((try? context.fetch(FetchDescriptor<MailThread>())) ?? []).filter { $0.labelIds.contains("DRAFT") }
        log.notice("new message draft cards: \(draftCards.map { "\($0.subject) [\($0.accountEmail)]" }.joined(separator: ", "), privacy: .public)")
        model.startNewMessage()
        log.notice("new message restored: to \(model.composer?.toText ?? "-", privacy: .public) subject \(model.composer?.subject ?? "-", privacy: .public) canSend \(model.composer?.canSend ?? false)")
        model.sendComposer()
        log.notice("new message sending: pending \(model.pendingSend?.threadKey ?? "-", privacy: .public)")
        RunLoop.main.run(until: Date().addingTimeInterval(5.6))
        let sent = ((try? context.fetch(FetchDescriptor<MailThread>())) ?? []).filter { $0.labelIds.contains("SENT") && $0.subject.hasPrefix("Type specimens, round") }
        let drafts = ((try? context.fetch(FetchDescriptor<MailThread>())) ?? []).filter { $0.labelIds.contains("DRAFT") }
        log.notice("new message sent: \(sent.count) in Sent, \(drafts.count) draft cards left, pending \(model.pendingSend == nil ? "cleared" : "still set", privacy: .public)")

        // Search over the cached demo threads.
        let all = (try? context.fetch(FetchDescriptor<MailThread>(sortBy: [SortDescriptor(\.lastDate, order: .reverse)]))) ?? []
        for query in ["lisbon", "from:theo", "is:unread", "type spec", "\u{00E9}l\u{00E9}ments", "zzz"] {
            let matcher = SearchMatcher(query)
            let hits = all.filter { matcher.matches(subject: $0.subject, participants: $0.participants, snippet: $0.snippet,
                                                    isUnread: $0.isUnread, isStarred: $0.isStarred) }
            log.notice("search \(query, privacy: .public): \(hits.map(\.subject).joined(separator: " | "), privacy: .public)")
        }

        // HTML sanitizing on the demo newsletter and receipt.
        for id in ["demo-13", "demo-14"] {
            let html = DemoData.messages(threadId: id, lastDate: Date()).first?.bodyHTML ?? ""
            let clean = HTMLSanitizer.sanitize(html)
            let leftovers = ["<script", "onload=", "<form", "<input", "<button", "alert("].filter { clean.lowercased().contains($0.lowercased()) }
            log.notice("html \(id, privacy: .public): \(html.count) -> \(clean.count) chars, remote images \(HTMLSanitizer.hasRemoteImages(html)), rich \(HTMLSanitizer.isRich(html)), leftovers \(leftovers.isEmpty ? "none" : leftovers.joined(separator: ","), privacy: .public)")
        }

        // Attachments: demo files resolve; a Gmail-shaped message yields its attachment parts.
        for id in ["demo-4", "demo-8"] {
            let messages = DemoData.messages(threadId: id, lastDate: Date())
            for attachment in messages.flatMap(\.attachments) {
                let done = Task { try? await model.attachmentFile(attachment, threadKey: MailThread.key(DemoData.personal, id)) }
                var url: URL??
                Task { url = await done.value }
                let deadline = Date().addingTimeInterval(2)
                while url == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
                let path = (url ?? nil)?.path ?? "nil"
                log.notice("attachment \(attachment.filename, privacy: .public) \(attachment.size) bytes -> \(path, privacy: .public) exists \(FileManager.default.fileExists(atPath: path))")
            }
        }
        let gmailJSON = """
        {"id":"m1","threadId":"t1","payload":{"mimeType":"multipart/mixed","parts":[
          {"partId":"0","mimeType":"multipart/alternative","parts":[
            {"partId":"0.0","mimeType":"text/plain","body":{"size":5,"data":"SGVsbG8"}},
            {"partId":"0.1","mimeType":"text/html","body":{"size":12,"data":"PGI-SGVsbG88L2I-"}}]},
          {"partId":"1","mimeType":"application/pdf","filename":"Invoice 2026-114.pdf","body":{"size":48211,"attachmentId":"ANGjdJ8"}},
          {"partId":"2","mimeType":"image/png","filename":"logo.png","body":{"size":912,"attachmentId":"ANGjdK2"}}]}}
        """
        if let message = try? JSONDecoder().decode(GmailMessage.self, from: Data(gmailJSON.utf8)) {
            log.notice("gmail attachments: \(message.attachments.map { "\($0.filename) (\($0.size), \($0.gmailAttachmentId ?? "-"))" }.joined(separator: ", "), privacy: .public); plain \(message.plainTextBody.debugDescription, privacy: .public); html shown \(message.readableHTMLBody != nil)")
        }

        // Quoted history detection.
        let samples = [
            "Sounds good, see you then.\n\nOn Tue, Nov 10, 2026 at 7:14 PM Mara Ellison <mara@example.com> wrote:\n> Are you around on Sunday?\n> Dad keeps asking.",
            "Thanks!\n\nOn Tue, Nov 10, 2026 at 7:14 PM Mara Ellison <mara@example.com>\nwrote:\n\n> Hi",
            "Agreed.\n\n> earlier line one\n> earlier line two",
            "Noted.\n\n-----Original Message-----\nFrom: Theo\nSent: Monday",
            "No quotes here.\n\nJust two paragraphs.",
        ]
        for sample in samples {
            let split = QuotedHistory.split(sample)
            log.notice("quote split: main=\(split.main.debugDescription, privacy: .public) quoted=\((split.quoted ?? "nil").debugDescription, privacy: .public)")
        }
        // Message gaps: consecutive messages should sit 48pt apart with nothing between them.
        if let m0 = frames["message-0"], let m1 = frames["message-1"] {
            log.notice("message gap: \(m1.minY - m0.maxY)pt")
        }

        // MIME: a reply with bold/italic/bullets and one attachment.
        let attachment = FileManager.default.temporaryDirectory.appendingPathComponent("notes.txt")
        try? "Soup, bread, a long walk.".write(to: attachment, atomically: true, encoding: .utf8)
        let composer = Composer(threadKey: "probe", accountEmail: "me@example.com", mode: .reply,
                                subject: MIMEMessage.subject("Re: Sunday dinner?", prefix: "Re: "),
                                inReplyTo: "<abc123@mail.gmail.com>", references: "<root@mail.gmail.com> <abc123@mail.gmail.com>",
                                quotedText: nil, to: [EmailContact(name: "Mara Ellison", address: "mara@example.com")], cc: [],
                                body: RichText(runs: [.init(text: "Sunday "), .init(text: "works", bold: true),
                                                      .init(text: ". I'll bring "), .init(text: "rye", italic: true),
                                                      .init(text: ".\n\u{2022} bread\n\u{2022} a coat")]),
                                attachments: [attachment])
        model.setDisplayName("Zo\u{00EB} Ellison-Park", for: "me@example.com")
        if let message = try? model.buildMessage(composer) { log.notice("mime from with name: \(message.from, privacy: .public)") }
        model.setDisplayName("", for: "me@example.com")
        if let message = try? model.buildMessage(composer) {
            let fixed = MIMEMessage(from: message.from, to: message.to, cc: message.cc, subject: message.subject,
                                    inReplyTo: message.inReplyTo, references: message.references,
                                    plainText: message.plainText, html: message.html,
                                    attachments: message.attachments, boundarySeed: "PROBE")
            for line in fixed.rfc822.components(separatedBy: "\r\n") {
                log.notice("mime| \(line, privacy: .public)")
            }
            log.notice("mime html: \(message.html, privacy: .public)")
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
            let savedLayout = model.layout
            model.layout = .list
            model.closeThread()
            model.showThread(MailThread.key(DemoData.personal, "demo-16"))
            shot("layout-list")
            model.openFromList(MailThread.key(DemoData.personal, "demo-16"))
            shot("layout-list-open")
            model.backToList()
            model.layout = savedLayout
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
            for id in ["demo-13", "demo-14", "demo-16", "demo-17"] {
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
        guard UserDefaults.standard.bool(forKey: "LayoutProbe") else { return }
        probeSidebar()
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
