import Foundation
import Observation
import SwiftData

/// App state and the intents the UI calls. Views read from here and from @Query; they hold no logic.
@Observable
@MainActor
final class AppModel {
    var selection: Mailbox? = .unifiedInbox
    var selectedThreadKey: String?
    var isSyncing = false
    var isSigningIn = false
    var lastError: String?
    /// The conversation in the reading pane, once a thread is selected.
    var openThread: OpenThread?
    let reader = ReaderSettings()
    /// The in-window panel that's open, if any ("Aa" reading settings, or accounts from the gear).
    enum FloatingPanel { case reader, accounts }
    private(set) var openPanel: FloatingPanel?

    /// Whether the left sidebar is hidden. Persisted.
    private(set) var isSidebarCollapsed = UserDefaults.standard.bool(forKey: "SidebarCollapsed")
    /// Sidebar sections the user has collapsed ("unified" or an account email). Persisted.
    private(set) var collapsedSections: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "CollapsedSidebarSections") ?? [])

    var isConfigured: Bool { OAuthConfig.isConfigured }

    private let context: ModelContext
    private let sync: SyncEngine
    private var signInTask: Task<Void, Never>?
    private var autoRefreshTask: Task<Void, Never>?
    private var threadLoadTask: Task<Void, Never>?

    init(container: ModelContainer) {
        context = container.mainContext
        sync = SyncEngine(context: container.mainContext)
        if DemoData.isEnabled { DemoData.seedIfNeeded(container.mainContext) }
    }

    // MARK: - Accounts

    func addAccount() {
        guard signInTask == nil else { return }
        isSigningIn = true
        signInTask = Task {
            defer {
                isSigningIn = false
                signInTask = nil
            }
            do {
                let result = try await GoogleOAuth.signIn()
                try await TokenProvider.shared.store(result.tokens, for: result.email)
                let email = result.email
                if let existing = try context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first {
                    existing.needsReauth = false
                } else {
                    context.insert(MailAccount(email: email))
                }
                try context.save()
                await refresh()
            } catch is CancellationError {
                // User cancelled.
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func cancelSignIn() {
        signInTask?.cancel()
    }

    func removeAccount(_ email: String) {
        Task {
            await TokenProvider.shared.remove(email)
            do {
                try sync.deleteCache(for: email)
                try context.delete(model: MailAccount.self, where: #Predicate { $0.email == email })
                try context.save()
                if selection?.accountEmail == email { selection = .unifiedInbox }
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Sync

    func start() {
        guard autoRefreshTask == nil else { return }
        autoRefreshTask = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
            }
        }
    }

    func refresh() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let target = selection ?? .unifiedInbox
        let accounts = (try? context.fetch(FetchDescriptor<MailAccount>(sortBy: [SortDescriptor(\.addedAt)]))) ?? []

        for account in accounts where target.accountEmail == nil || target.accountEmail == account.email {
            if DemoData.isDemo(account.email) { continue }
            do {
                try await sync.syncLabels(for: account.email)
                try await sync.syncThreads(for: account.email, labelId: target.labelId)
                account.needsReauth = false
            } catch AuthError.signedOut {
                account.needsReauth = true
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .notConnectedToInternet {
                // Offline: keep showing the cache.
            } catch {
                lastError = error.localizedDescription
            }
        }
        try? context.save()
    }

    func select(_ mailbox: Mailbox?) {
        guard mailbox != selection else { return }
        selection = mailbox
        closeThread()
        Task { await refresh() }
    }

    // MARK: - Sidebar

    func isCollapsed(_ section: String) -> Bool { collapsedSections.contains(section) }

    func togglePanel(_ panel: FloatingPanel) { openPanel = openPanel == panel ? nil : panel }
    func closePanel() { openPanel = nil }

    func toggleSidebar() {
        if openPanel == .accounts { openPanel = nil }
        isSidebarCollapsed.toggle()
        UserDefaults.standard.set(isSidebarCollapsed, forKey: "SidebarCollapsed")
    }

    func toggleSection(_ section: String) {
        if collapsedSections.remove(section) == nil { collapsedSections.insert(section) }
        UserDefaults.standard.set(collapsedSections.sorted(), forKey: "CollapsedSidebarSections")
    }

    // MARK: - Reading

    /// Selects a thread, marks it read (locally, for demo accounts) and loads its messages into `openThread`.
    func showThread(_ key: String) {
        guard key != selectedThreadKey else { return }
        if composer != nil { collapseComposer() }
        selectedThreadKey = key
        threadLoadTask?.cancel()

        guard let thread = cachedThread(key) else {
            openThread = nil
            return
        }
        if DemoData.isDemo(thread.accountEmail) {
            // Demo messages are local: open with them already in place, so the pane lands on the newest one.
            openThread = OpenThread(key: key, subject: thread.subject,
                                    messages: demoMessages(thread),
                                    isLoading: false)
            markReadLocally(thread)
            return
        }
        openThread = OpenThread(key: key, subject: thread.subject, messages: [], isLoading: true)

        threadLoadTask = Task {
            let messages = await loadThread(key)
            guard !Task.isCancelled, selectedThreadKey == key else { return }
            openThread = OpenThread(key: key, subject: thread.subject, messages: messages, isLoading: false)
        }
    }

    func closeThread() {
        if composer != nil { collapseComposer() }
        threadLoadTask?.cancel()
        selectedThreadKey = nil
        openThread = nil
    }

    /// Messages of a thread, oldest first. Demo threads come from DemoData; real ones from Gmail (format=full).
    func loadThread(_ key: String) async -> [ThreadMessage] {
        guard let thread = cachedThread(key) else { return [] }
        if DemoData.isDemo(thread.accountEmail) {
            return demoMessages(thread)
        }
        let account = thread.accountEmail
        do {
            let remote = try await GmailClient(email: account).thread(id: thread.threadId, format: "full")
            return (remote.messages ?? []).map { ThreadMessage(gmail: $0, me: account) }
        } catch is CancellationError {
            return []
        } catch AuthError.signedOut {
            (try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == account })))?
                .first?.needsReauth = true
            return []
        } catch {
            lastError = error.localizedDescription
            return []
        }
    }

    // MARK: - Composing

    /// The inline reply/forward in the reading pane, if one is open.
    private(set) var composer: Composer?
    /// A just-sent message still inside its undo window.
    private(set) var pendingSend: PendingSend?
    static let undoWindow: Duration = .seconds(5)

    private var pendingSendTask: Task<Void, Never>?
    private var undoSnapshot: Composer?
    private var draftSaveTask: Task<Void, Never>?
    /// Demo mode: replies sent this session, and each thread's original last date (its script's anchor).
    private var demoSent: [String: [ThreadMessage]] = [:]
    private var demoAnchors: [String: Date] = [:]

    /// Opens the composer for the open thread: restores its saved draft if there is one, otherwise starts fresh.
    func startComposer(_ mode: Composer.Mode) {
        guard let open = openThread, let thread = cachedThread(open.key) else { return }
        if let composer, composer.threadKey == open.key { return }
        if let restored = restoreDraft(for: thread, open: open) {
            composer = restored
            return
        }
        composer = makeComposer(mode, thread: thread, open: open)
    }

    /// Esc: closes the composer but keeps the draft.
    func collapseComposer() {
        guard let composer else { return }
        draftSaveTask?.cancel()
        if composer.body.isBlank && composer.attachments.isEmpty {
            deleteDraft(composer.threadKey)
        } else {
            saveDraft(composer)
        }
        self.composer = nil
    }

    func discardComposer() {
        guard let composer else { return }
        draftSaveTask?.cancel()
        deleteDraft(composer.threadKey)
        self.composer = nil
    }

    /// Called as the user types or edits recipients; autosaves the draft shortly after they pause.
    func composerDidChange() {
        guard let composer else { return }
        draftSaveTask?.cancel()
        draftSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, self.composer === composer else { return }
            saveDraft(composer)
        }
    }

    func setComposerBody(_ body: RichText) {
        guard let composer, composer.body != body else { return }
        composer.body = body
        composerDidChange()
    }

    func setComposerRecipients(to: String? = nil, cc: String? = nil) {
        guard let composer else { return }
        if let to { composer.toText = to }
        if let cc { composer.ccText = cc }
        composerDidChange()
    }

    func showRecipientFields() { composer?.showsFields = true }

    func addAttachments(_ urls: [URL]) {
        guard let composer else { return }
        composer.attachments += urls.filter { url in !composer.attachments.contains(url) }
        composerDidChange()
    }

    func removeAttachment(_ url: URL) {
        composer?.attachments.removeAll { $0 == url }
        composerDidChange()
    }

    /// Sends after the undo window: the message shows in the thread right away; Undo brings the composer back.
    func sendComposer() {
        guard let composer, composer.canSend else { return }
        draftSaveTask?.cancel()
        let localId = "local-\(UUID().uuidString)"
        let sent = ThreadMessage(id: localId, from: "me",
                                 to: composer.toContacts.map(\.displayName).joined(separator: ", "),
                                 date: Date(),
                                 bodyText: [composer.body.readingText, composer.quotedText ?? ""]
                                    .filter { !$0.isEmpty }.joined(separator: "\n\n"))
        if openThread?.key == composer.threadKey { openThread?.messages.append(sent) }
        deleteDraft(composer.threadKey)
        undoSnapshot = composer
        self.composer = nil
        pendingSend = PendingSend(threadKey: composer.threadKey, messageId: localId)

        pendingSendTask?.cancel()
        pendingSendTask = Task {
            try? await Task.sleep(for: Self.undoWindow)
            guard !Task.isCancelled else { return }
            await deliver(composer, optimistic: sent)
        }
    }

    func undoSend() {
        guard let pending = pendingSend, let snapshot = undoSnapshot else { return }
        pendingSendTask?.cancel()
        pendingSend = nil
        undoSnapshot = nil
        if openThread?.key == pending.threadKey {
            openThread?.messages.removeAll { $0.id == pending.messageId }
            composer = snapshot
            saveDraft(snapshot)
        } else {
            saveDraft(snapshot)
        }
    }

    private func deliver(_ composer: Composer, optimistic: ThreadMessage) async {
        defer {
            if pendingSend?.messageId == optimistic.id { pendingSend = nil }
            undoSnapshot = nil
        }
        guard let thread = cachedThread(composer.threadKey) else { return }

        if DemoData.isDemo(thread.accountEmail) {
            if demoAnchors[thread.key] == nil { demoAnchors[thread.key] = thread.lastDate }
            demoSent[thread.key, default: []].append(optimistic)
            thread.snippet = String(optimistic.bodyText.prefix(140))
            thread.lastDate = optimistic.date
            thread.messageCount += 1
            try? context.save()
            return
        }

        do {
            let message = try buildMessage(composer)
            try await GmailClient(email: thread.accountEmail).send(raw: message.raw, threadId: thread.threadId)
            let messages = await loadThread(thread.key)
            if openThread?.key == thread.key, !messages.isEmpty { openThread?.messages = messages }
            await refresh()
        } catch {
            lastError = "Couldn't send: \(error.localizedDescription)"
            if openThread?.key == thread.key {
                openThread?.messages.removeAll { $0.id == optimistic.id }
                self.composer = composer
            }
            saveDraft(composer)
        }
    }

    /// The MIME message for a composer (exposed for checking the output).
    func buildMessage(_ composer: Composer) throws -> MIMEMessage {
        let attachments = try composer.attachments.map { url in
            MIMEMessage.Attachment(filename: url.lastPathComponent, data: try Data(contentsOf: url))
        }
        var plain = composer.body.plainText
        var html = composer.body.html
        if let quoted = composer.quotedText {
            plain += "\n\n" + quoted
            html += "<br><blockquote style=\"margin:0 0 0 .8ex;border-left:1px solid #ccc;padding-left:1ex\">"
                + RichText.escape(quoted).replacingOccurrences(of: "\n", with: "<br>") + "</blockquote>"
        }
        return MIMEMessage(from: composer.accountEmail, to: composer.toContacts, cc: composer.ccContacts,
                           subject: composer.subject, inReplyTo: composer.inReplyTo, references: composer.references,
                           plainText: plain, html: html, attachments: attachments)
    }

    private func makeComposer(_ mode: Composer.Mode, thread: MailThread, open: OpenThread) -> Composer {
        let me = thread.accountEmail
        let messages = open.messages
        let last = messages.last
        let target = messages.last(where: { !$0.isFromMe }) ?? last
        func contact(_ name: String) -> EmailContact {
            let slug = name.lowercased().split(separator: " ").first.map(String.init) ?? "someone"
            return EmailContact(name: name, address: "\(slug)@example.com")
        }
        func notMe(_ list: [EmailContact]) -> [EmailContact] { list.filter { $0.address != me && $0.name != "me" } }
        func sender(_ message: ThreadMessage) -> EmailContact {
            message.replyToContact ?? message.fromContact ?? contact(message.from)
        }
        func recipients(_ message: ThreadMessage) -> [EmailContact] {
            if !message.toContacts.isEmpty { return message.toContacts }
            return message.to.components(separatedBy: ", ").filter { !$0.isEmpty && $0 != "me" }.map(contact)
        }

        var to: [EmailContact] = []
        var cc: [EmailContact] = []
        if let target {
            switch mode {
            case .reply:
                to = target.isFromMe ? notMe(recipients(target)) : [sender(target)]
            case .replyAll:
                var all = target.isFromMe ? [] : [sender(target)]
                all += notMe(recipients(target))
                var seen = Set<String>()
                to = all.filter { seen.insert($0.address).inserted }
                cc = notMe(target.ccContacts).filter { seen.insert($0.address).inserted }
            case .forward:
                break
            }
        }

        let originalSubject = last?.subject ?? open.subject
        let quoted: String? = mode == .forward ? last.map { message in
            ["---------- Forwarded message ----------",
             "From: \(message.fromContact?.headerValue ?? message.from)",
             "Date: \(MailDateText.reading(message.date))",
             "Subject: \(originalSubject)",
             "To: \(message.toContacts.isEmpty ? message.to : message.toContacts.map(\.headerValue).joined(separator: ", "))",
             "",
             message.bodyText].joined(separator: "\n")
        } : nil
        let references = [last?.references, last?.messageIdHeader].compactMap { $0 }.joined(separator: " ")
        return Composer(threadKey: open.key, accountEmail: me, mode: mode,
                        subject: MIMEMessage.subject(originalSubject, prefix: mode == .forward ? "Fwd: " : "Re: "),
                        inReplyTo: mode == .forward ? nil : last?.messageIdHeader,
                        references: mode == .forward || references.isEmpty ? nil : references,
                        quotedText: quoted, to: to, cc: cc)
    }

    // MARK: Drafts

    private func draft(for key: String) -> ReplyDraft? {
        try? context.fetch(FetchDescriptor<ReplyDraft>(predicate: #Predicate { $0.threadKey == key })).first
    }

    private func saveDraft(_ composer: Composer) {
        let body = (try? JSONEncoder().encode(composer.body)) ?? Data()
        let paths = composer.attachments.map(\.path)
        if let existing = draft(for: composer.threadKey) {
            existing.mode = composer.mode.rawValue
            existing.toText = composer.toText
            existing.ccText = composer.ccText
            existing.bodyData = body
            existing.attachmentPaths = paths
            existing.updatedAt = Date()
        } else {
            context.insert(ReplyDraft(threadKey: composer.threadKey, mode: composer.mode.rawValue, toText: composer.toText,
                                      ccText: composer.ccText, bodyData: body, attachmentPaths: paths))
        }
        cachedThread(composer.threadKey)?.hasDraft = true
        try? context.save()
    }

    private func deleteDraft(_ key: String) {
        if let existing = draft(for: key) { context.delete(existing) }
        cachedThread(key)?.hasDraft = false
        try? context.save()
    }

    private func restoreDraft(for thread: MailThread, open: OpenThread) -> Composer? {
        guard let saved = draft(for: thread.key), let mode = Composer.Mode(rawValue: saved.mode) else { return nil }
        let base = makeComposer(mode, thread: thread, open: open)
        base.toText = saved.toText
        base.ccText = saved.ccText
        base.body = (try? JSONDecoder().decode(RichText.self, from: saved.bodyData)) ?? RichText()
        base.attachments = saved.attachmentPaths.map { URL(fileURLWithPath: $0) }
        return base
    }

    private func demoMessages(_ thread: MailThread) -> [ThreadMessage] {
        DemoData.messages(threadId: thread.threadId, lastDate: demoAnchors[thread.key] ?? thread.lastDate)
            + (demoSent[thread.key] ?? [])
    }

    // MARK: - Reader settings

    func increaseTextSize() { reader.increaseSize() }
    func decreaseTextSize() { reader.decreaseSize() }
    func setTextSize(_ size: Double) { reader.setBodySize(size) }
    func setWarmth(_ warmth: Double) { reader.setWarmth(warmth) }
    func toggleDarkMode() { reader.darkMode.toggle() }

    // MARK: - Private

    private func cachedThread(_ key: String) -> MailThread? {
        try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first
    }

    /// Demo accounts never talk to Gmail, so clear UNREAD and the inbox badge in the cache directly.
    private func markReadLocally(_ thread: MailThread) {
        guard thread.isUnread else { return }
        let ids = thread.labelIds
        thread.setLabels(ids.filter { $0 != "UNREAD" })
        if ids.contains("INBOX") {
            let labelKey = MailLabel.key(thread.accountEmail, "INBOX")
            if let inbox = try? context.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == labelKey })).first {
                inbox.unreadCount = max(0, inbox.unreadCount - 1)
            }
        }
        try? context.save()
    }
}

extension ThreadMessage {
    init(gmail message: GmailMessage, me: String) {
        func names(_ header: String?) -> String {
            EmailContact.list(header)
                .map { $0.address == me ? "me" : $0.displayName }
                .joined(separator: ", ")
        }
        self.init(id: message.id,
                  from: names(message.header("From")),
                  to: names(message.header("To")),
                  date: message.date,
                  bodyText: message.plainTextBody,
                  fromContact: EmailContact.list(message.header("From")).first,
                  replyToContact: EmailContact.list(message.header("Reply-To")).first,
                  toContacts: EmailContact.list(message.header("To")),
                  ccContacts: EmailContact.list(message.header("Cc")),
                  messageIdHeader: message.header("Message-ID") ?? message.header("Message-Id"),
                  references: message.header("References"),
                  subject: message.header("Subject"))
    }
}
