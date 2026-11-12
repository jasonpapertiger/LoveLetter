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
        selectedThreadKey = key
        threadLoadTask?.cancel()

        guard let thread = cachedThread(key) else {
            openThread = nil
            return
        }
        if DemoData.isDemo(thread.accountEmail) {
            // Demo messages are local: open with them already in place, so the pane lands on the newest one.
            openThread = OpenThread(key: key, subject: thread.subject,
                                    messages: DemoData.messages(threadId: thread.threadId, lastDate: thread.lastDate),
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
        threadLoadTask?.cancel()
        selectedThreadKey = nil
        openThread = nil
    }

    /// Messages of a thread, oldest first. Demo threads come from DemoData; real ones from Gmail (format=full).
    func loadThread(_ key: String) async -> [ThreadMessage] {
        guard let thread = cachedThread(key) else { return [] }
        if DemoData.isDemo(thread.accountEmail) {
            return DemoData.messages(threadId: thread.threadId, lastDate: thread.lastDate)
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
            guard let header, !header.isEmpty else { return "" }
            return header.split(separator: ",")
                .map { part in
                    let value = String(part)
                    return EmailAddress.address(value) == me ? "me" : EmailAddress.displayName(value)
                }
                .joined(separator: ", ")
        }
        self.init(id: message.id,
                  from: names(message.header("From")),
                  to: names(message.header("To")),
                  date: message.date,
                  bodyText: message.plainTextBody)
    }
}
