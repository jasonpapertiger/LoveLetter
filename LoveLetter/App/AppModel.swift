import AppKit
import Foundation
import OSLog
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
    /// A short, human note for something that went wrong (shown quietly under the list, then it fades). Details
    /// go to the console, never email content.
    var lastError: String? {
        didSet {
            errorTask?.cancel()
            guard lastError != nil else { return }
            errorTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                self?.lastError = nil
                self?.lastErrorRetry = false
            }
        }
    }
    /// The note offers "Retry" (a refresh).
    var lastErrorRetry = false
    @ObservationIgnored private var errorTask: Task<Void, Never>?
    private static let errorLog = Logger(subsystem: "com.papertiger.loveletter", category: "Errors")

    /// Records an error: a plain sentence for the person, the details for the console.
    func report(_ message: String, _ error: Error, retry: Bool = false) {
        // A sign-in that expired isn't an alert: the account shows "Sign in again" quietly instead.
        if case AuthError.signedOut(let email) = error {
            setNeedsReauth(true, for: email)
            return
        }
        Self.errorLog.error("\(message, privacy: .public): \(String(describing: error), privacy: .public)")
        lastErrorRetry = retry
        lastError = message
    }
    /// The conversation in the reading pane, once a thread is selected.
    var openThread: OpenThread? {
        didSet { syncConversation() }
    }
    let reader = ReaderSettings()
    /// The in-window panel that's open, if any: "Aa" reading settings, or the settings window from the gear.
    enum FloatingPanel { case reader, settings }
    private(set) var openPanel: FloatingPanel?

    enum SettingsSection: String, CaseIterable, Identifiable {
        case accounts, layout, privacy, shortcuts, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .accounts: "Accounts"
            case .layout: "Layout"
            case .privacy: "Privacy"
            case .shortcuts: "Keyboard shortcuts"
            case .about: "About"
            }
        }
    }

    /// The settings section last shown. Persisted.
    var settingsSection: SettingsSection =
        SettingsSection(rawValue: AppDefaults.store.string(forKey: "SettingsSection") ?? "") ?? .accounts {
        didSet { AppDefaults.store.set(settingsSection.rawValue, forKey: "SettingsSection") }
    }

    func openSettings(_ section: SettingsSection? = nil) {
        if let section { settingsSection = section }
        openPanel = .settings
    }

    /// Whether the left sidebar is hidden. Persisted.
    private(set) var isSidebarCollapsed = AppDefaults.store.bool(forKey: "SidebarCollapsed")

    var isConfigured: Bool { OAuthConfig.isConfigured }

    private let context: ModelContext
    /// The store, for the Assistant's extension (in its own file).
    var modelContextForAssistant: ModelContext { context }
    /// Syncing (internal so tests can give it a fake Gmail).
    let sync: SyncEngine
    /// Where triage and label changes go (Gmail; tests use a fake that behaves like Gmail).
    @ObservationIgnored var makeWriter: (String) -> any GmailThreadWriter = { GmailClient(email: $0) }
    /// Deleting for good asks for full Gmail access first; tests answer it themselves.
    @ObservationIgnored var fullAccessCheck: ((String) async -> Bool)?
    private var signInTask: Task<Void, Never>?
    private var autoRefreshTask: Task<Void, Never>?
    private var threadLoadTask: Task<Void, Never>?

    // The Assistant page (see AppModel+Assistant).
    var assistantThreads: [Assistant.Thread] = []
    var assistantDigests: [String: Assistant.Digest] = [:]
    /// Working out digests (the page fills in as they come).
    var assistantWorking = false
    var assistantQuestion = ""
    var assistantAnswer: String?
    var assistantResults: [Assistant.Thread] = []
    var assistantAsking = false
    @ObservationIgnored var assistantModel: any AssistantModel = AppleAssistantModel()
    /// Tests, demo and stress runs never start the real `claude` (a stand-in says it isn't there).
    @ObservationIgnored var claudeAssistant = ClaudeAssistant(runner: LaunchMode.current.inMemory ? NoClaude() as any ClaudeRunning : ClaudeRunner())
    /// Which AI does the Assistant's work (Settings › Privacy). Claude unless changed.
    enum AssistantEngine: String, CaseIterable { case apple, claude }
    private(set) var assistantEngine = LaunchMode.current.inMemory ? AssistantEngine.claude
        : AssistantEngine(rawValue: AppDefaults.store.string(forKey: "AssistantEngine") ?? "") ?? .claude
    /// Shown quietly on the page when Claude was chosen but couldn't be used (Apple stood in).
    var assistantNote: String?

    func setAssistantEngine(_ engine: AssistantEngine) {
        assistantEngine = engine
        if !LaunchMode.current.inMemory { AppDefaults.store.set(engine.rawValue, forKey: "AssistantEngine") }
        assistantDigests = [:]   // never the other engine's wording, even for a moment
        if isAssistantOpen { loadAssistant() }
    }
    @ObservationIgnored var assistantCache = AssistantCache.shared
    @ObservationIgnored var assistantTask: Task<Void, Never>?
    /// Quiet progress while the page fills in: emails read so far, and how many there are to read.
    var assistantProgress: (done: Int, total: Int)?
    /// What the running load is for (account and engine).
    @ObservationIgnored var assistantJob: String?
    @ObservationIgnored var assistantAskTask: Task<Void, Never>?

    // Recipient suggestions (see AppModel+People).
    /// Everyone in the people book, per account; matched as you type.
    @ObservationIgnored var peopleSnapshot: [String: [Person]] = [:]
    @ObservationIgnored var peopleBook = PeopleBook.shared
    /// Bumped when a Google contacts choice is made (the composer's one-time question goes).
    var peopleVersion = 0
    var suggestsMacContacts = LaunchMode.current.inMemory ? false
        : AppDefaults.store.bool(forKey: "SuggestsMacContacts")

    /// Every account's address, hidden ones too.
    var allAccountEmails: [String] {
        ((try? context.fetch(FetchDescriptor<MailAccount>())) ?? []).map(\.email)
    }

    init(container: ModelContainer) {
        context = container.mainContext
        sync = SyncEngine(context: container.mainContext)
        saveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: container.mainContext,
                                                              queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dataVersion += 1 }
        }
        if DemoData.isEnabled {
            DemoData.seedIfNeeded(container.mainContext)
            DemoData.addExtrasIfNeeded(container.mainContext)
            DemoData.markRepliedThreads(container.mainContext)
        } else {
            DemoData.remove(container.mainContext)
        }
        // Scheduled messages: cards for the waiting ones; anything that came due while closed goes now.
        reconcileScheduledCards()
        startScheduleClock()
        ensureArchiveMailboxes()
        refreshHiddenAccounts()
        // One account at a time: start in the shown account's Inbox.
        if sidebarScope != nil { selection = scopeInbox }
        refreshPitchKeys()
        sortPitches()
        // An archive/spam/delete still in its undo window when the app quit goes to Gmail now.
        commitTriageSavedAtQuit()
        if !LaunchMode.current.inMemory {
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.saveTriageForQuit() }
            }
        }
        sync.onThreads = { [weak self] email, threads in
            self?.recordPeople(threads.flatMap { $0.messages ?? [] }, account: email)
        }
        if !LaunchMode.current.inMemory { startPeople() }
        #if DEBUG
        Self.probeLog.notice("reader body size at launch: \(self.reader.bodySize, privacy: .public)")
        #endif
        // Signatures can change in Gmail: fetch them again at launch.
        let signed = ((try? context.fetch(FetchDescriptor<MailAccount>())) ?? []).filter(\.includesSignature).map(\.email)
        if !signed.isEmpty { Task { for email in signed { await refreshSignature(for: email) } } }
    }

    // MARK: - Accounts

    /// Signs in again an account whose sign-in expired: the same Google flow, suggesting that address. Its cache,
    /// settings, colour and nickname stay as they were; syncing picks up where it left off.
    func signInAgain(_ email: String) { addAccount(loginHint: email) }

    func addAccount(loginHint: String? = nil) {
        guard signInTask == nil else { return }
        isSigningIn = true
        signInTask = Task {
            defer {
                isSigningIn = false
                signInTask = nil
            }
            do {
                let result = try await GoogleOAuth.signIn(loginHint: loginHint)
                try await TokenProvider.shared.store(result.tokens, for: result.email)
                let email = result.email
                if let existing = try context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first {
                    existing.needsReauth = false
                } else {
                    context.insert(MailAccount(email: email))
                }
                try context.save()
                ensureArchiveMailboxes()
                accountOrderMemo = nil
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

    // MARK: Hidden accounts

    /// Accounts set aside (observed: lists, counts and the sidebar follow it).
    private(set) var hiddenAccounts: Set<String> = []

    func refreshHiddenAccounts() {
        accountOrderMemo = nil
        let hidden = Set(((try? context.fetch(FetchDescriptor<MailAccount>())) ?? []).filter(\.isHidden).map(\.email))
        if hidden != hiddenAccounts { hiddenAccounts = hidden }
    }

    func isHidden(_ email: String) -> Bool { hiddenAccounts.contains(email) }

    /// Hides or shows an account: it stays signed in and keeps its settings; hidden, it leaves the sidebar, the
    /// All accounts lists, every count and the Dock, Pitches and the From line, and isn't synced.
    func setHidden(_ hidden: Bool, for email: String) {
        guard let account = try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first,
              account.isHidden != hidden else { return }
        account.isHidden = hidden
        try? context.save()
        refreshHiddenAccounts()
        if hidden, selection?.accountEmail == email { select(scopeInbox) }
        if hidden, let key = openThread?.key, cachedThread(key)?.accountEmail == email { closeThread() }
        if !hidden { Task { await refresh() } }
    }

    func removeAccount(_ email: String) {
        Task {
            await TokenProvider.shared.remove(email)
            forgetPeople(for: email)
            do {
                try sync.deleteCache(for: email)
                try context.delete(model: MailAccount.self, where: #Predicate { $0.email == email })
                try context.save()
                accountOrderMemo = nil
                if selection?.accountEmail == email { selection = scopeInbox }
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Sync

    /// Syncs every two minutes while the app is active, and as soon as it becomes active again.
    func start() {
        guard autoRefreshTask == nil else { return }
        autoRefreshTask = Task {
            while !Task.isCancelled {
                if NSApplication.shared.isActive { await refresh() }
                try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
            }
        }
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.refresh() }
            }
        }
    }

    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    /// A refresh was asked for while one was running (e.g. switching mailbox mid-sync); run again after.
    private var refreshAgain = false
    /// Accounts whose Gmail display name was already checked this launch.
    private var checkedSenderNames: Set<String> = []

    func refresh() async {
        guard !isSyncing else {
            refreshAgain = true
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            if refreshAgain {
                refreshAgain = false
                Task { await refresh() }
            }
        }
        sync.protectedKeys = pendingTriage.map { [$0.threadKey] } ?? []
        if pendingTriage != nil { syncedDuringTriage = true }

        let target = selection ?? .unifiedInbox
        let accounts = (try? context.fetch(FetchDescriptor<MailAccount>(sortBy: [SortDescriptor(\.addedAt)]))) ?? []

        // Signed-out accounts wait for the person to sign in again: no retries, no alerts.
        let emails = accounts.filter { !$0.needsReauth }.map(\.email)
        for email in emails where (target.accountEmail == nil || target.accountEmail == email) && !isHidden(email) {
            if DemoData.isDemo(email) { continue }
            do {
                try await sync.syncLabels(for: email)
                reapplyPendingToCounts(account: email)
                if checkedSenderNames.insert(email).inserted { await syncSenderName(for: email) }
                switch LabelCatalog.gmailRequest(for: target.labelId) {
                case .label(let label)?:
                    try await sync.syncThreads(for: email, labelId: label, maxResults: syncMaxResults)
                case .query(let query)?:
                    try await sync.syncThreads(for: email, labelId: nil, query: query, maxResults: syncMaxResults)
                case nil:
                    break   // local only (Scheduled)
                }
                setNeedsReauth(false, for: email)
            } catch AuthError.signedOut {
                setNeedsReauth(true, for: email)
            } catch is CancellationError {
                return
            } catch let error as URLError where Self.quietNetworkErrors.contains(error.code) {
                // Offline, waking from sleep, or cancelled: keep showing the cache.
            } catch {
                report("Couldn\u{2019}t refresh your mail", error, retry: true)
            }
        }
        if context.hasChanges { try? context.save() }
        sortPitches()
        if isAssistantOpen { loadAssistant() }
        if !LaunchMode.current.inMemory { Task { await refreshGoogleContactsIfDue() } }
    }

    /// ⌘R: a refresh that shows itself quietly (the shimmer at the top of the list).
    private(set) var isManualRefreshing = false

    func refreshFromShortcut() {
        guard !isManualRefreshing else { return }
        isManualRefreshing = true
        Task {
            await refresh()
            try? await Task.sleep(for: .milliseconds(350))   // long enough to be seen, even when it's instant
            isManualRefreshing = false
        }
    }

    /// Network errors that aren't worth an alert: the cache stays on screen and the next sync retries.
    static let quietNetworkErrors: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .timedOut,
                                                          .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                                                          .cancelled, .internationalRoamingOff, .dataNotAllowed]

    /// Re-fetches the account by address (it may have been removed during an await) and sets the flag if changed.
    private func setNeedsReauth(_ value: Bool, for email: String) {
        guard let account = try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first,
              account.needsReauth != value else { return }
        account.needsReauth = value
    }

    func select(_ mailbox: Mailbox?) {
        if searchQuery != nil { closeSearch() }
        // The mailbox that's already open: back to its list (the open email closes, as with Esc).
        guard mailbox != selection else {
            if showsListReader { backToList() } else if openThread != nil { closeThread() }
            return
        }
        let tabs: Set<String> = ["INBOX", LabelCatalog.pitches]
        if !(tabs.contains(selection?.labelId ?? "") && tabs.contains(mailbox?.labelId ?? "")) { tabDirection = 0 }
        selection = mailbox
        closeThread()
        if isAssistantOpen { clearAssistantQuestion(); loadAssistant() }
        Task { await refresh() }
    }

    // MARK: - Sidebar


    // MARK: Sidebar account picker

    /// The account the sidebar shows, remembered (one account at a time: there's no combined view).
    private(set) var sidebarAccount: String? = LaunchMode.current.inMemory ? nil
        : AppDefaults.store.string(forKey: "SidebarAccount")

    /// The accounts the picker offers (not hidden), oldest first.
    var visibleAccountEmails: [String] { accountsInOrder().visible }

    /// The account the sidebar shows: the picker's choice, else the first account (nil only with no accounts).
    var sidebarScope: String? {
        let visible = visibleAccountEmails
        if let chosen = sidebarAccount, visible.contains(chosen) { return chosen }
        return visible.first
    }

    /// The shown account's Inbox (with no accounts, the empty combined one).
    var scopeInbox: Mailbox { sidebarScope.map { .account(email: $0, labelId: "INBOX") } ?? .unifiedInbox }

    /// What the picker's counts show beside each account.
    enum AccountCountStyle: String, CaseIterable { case unread, total }
    private(set) var accountCountStyle = LaunchMode.current.inMemory ? AccountCountStyle.unread
        : AccountCountStyle(rawValue: AppDefaults.store.string(forKey: "AccountCounts") ?? "") ?? .unread

    func setAccountCountStyle(_ style: AccountCountStyle) {
        accountCountStyle = style
        if !LaunchMode.current.inMemory { AppDefaults.store.set(style.rawValue, forKey: "AccountCounts") }
    }

    /// The picker's number for an account: its Inbox's new mail, or every conversation in its Inbox (pitches
    /// aside either way).
    func accountCount(_ labels: [MailLabel], account: String) -> Int {
        switch accountCountStyle {
        case .unread: return inboxUnreadShown(labels, account: account)
        case .total:
            let pitches = sortsPitches ? pitchKeys.filter { $0.hasPrefix(account + "|") }.count : 0
            if DemoData.isDemo(account) || !labels.contains(where: { $0.accountEmail == account && $0.labelId == "INBOX" && $0.totalCount > 0 }) {
                let token = MailThread.token("INBOX")
                let local = (try? context.fetchCount(FetchDescriptor<MailThread>(
                    predicate: #Predicate { $0.accountEmail == account && $0.labelTokens.contains(token) }))) ?? 0
                return max(0, local - pitches)
            }
            let total = labels.first { $0.accountEmail == account && $0.labelId == "INBOX" }?.totalCount ?? 0
            return max(0, total - pitches)
        }
    }

    /// Picks the account (nil: all) and keeps the same mailbox open in it (Inbox if it has no such mailbox).
    func chooseSidebarAccount(_ email: String?) {
        sidebarAccount = email
        if !LaunchMode.current.inMemory { AppDefaults.store.set(email, forKey: "SidebarAccount") }
        let labelId = selection?.labelId ?? "INBOX"
        guard let scope = sidebarScope else { return select(.unified(labelId: labelId)) }
        let key = MailLabel.key(scope, labelId)
        let exists = ((try? context.fetchCount(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == key }))) ?? 0) > 0
        let local = [LabelCatalog.pitches, LabelCatalog.assistant].contains(labelId)
        select(.account(email: scope, labelId: exists || local ? labelId : "INBOX"))
    }

    /// Keeps the open mailbox inside the sidebar's scope (an account hidden or added, or only one left).
    func fitSelectionToSidebar() {
        guard let current = selection else { return }
        switch (current, sidebarScope) {
        case (.unified, let scope?): chooseSidebarAccount(scope)
        case (.account(let email, _), let scope?) where email != scope: chooseSidebarAccount(scope)
        case (.account, nil): chooseSidebarAccount(nil)
        default: break
        }
    }

    /// The mailboxes past Drafts sit under "More" (remembered open or closed).
    private(set) var sidebarMoreOpen = LaunchMode.current.inMemory ? false
        : AppDefaults.store.bool(forKey: "SidebarMoreOpen")

    func toggleSidebarMore() {
        sidebarMoreOpen.toggle()
        if !LaunchMode.current.inMemory { AppDefaults.store.set(sidebarMoreOpen, forKey: "SidebarMoreOpen") }
    }

    func togglePanel(_ panel: FloatingPanel) { openPanel = openPanel == panel ? nil : panel }
    func closePanel() { openPanel = nil }

    func toggleSidebar() {
        isSidebarCollapsed.toggle()
        AppDefaults.store.set(isSidebarCollapsed, forKey: "SidebarCollapsed")
    }

    /// The window is too narrow for the sidebar: it steps aside (without changing your choice) and comes back when
    /// there's room.
    private(set) var sidebarAutoHidden = false
    func setSidebarAutoHidden(_ hidden: Bool) { if sidebarAutoHidden != hidden { sidebarAutoHidden = hidden } }
    var sidebarHidden: Bool { isSidebarCollapsed || sidebarAutoHidden }

    // MARK: - Reading

    /// Selects a thread, marks it read (locally, for demo accounts) and loads its messages into `openThread`.
    func showThread(_ key: String) {
        if let item = scheduledItem(forKey: key) {
            guard key != selectedThreadKey else { return }
            if composer != nil { collapseComposer() }
            threadLoadTask?.cancel()
            conversation = nil
            selectedThreadKey = key
            openThread = OpenThread(key: key, subject: item.subject.isEmpty ? "(no subject)" : item.subject,
                                    messages: [scheduledPreview(item)], isLoading: false)
            return
        }
        if key.hasSuffix("|" + Self.newDraftThreadId) {
            selectedThreadKey = key
            openThread = nil
            return startNewMessage()
        }
        guard key != selectedThreadKey else { return }
        if composer != nil { collapseComposer() }
        detailsMessageId = nil
        conversation = nil
        selectedThreadKey = key
        threadLoadTask?.cancel()

        guard let thread = cachedThread(key) else {
            openThread = nil
            return
        }
        if DemoData.isDemo(thread.accountEmail) {
            // Demo messages are local: open with them already in place, so the pane lands on the newest one.
            let messages = demoMessages(thread)
            reconcileDemoThread(thread, with: messages)
            openThread = OpenThread(key: key, subject: thread.subject, messages: messages, isLoading: false)
            setUnread(false, thread: thread)
            return
        }
        openThread = OpenThread(key: key, subject: thread.subject, messages: [], isLoading: true)
        if thread.isUnread { setUnread(false, thread: thread) }

        threadLoadTask = Task {
            // Opened before: show it at once from this Mac, then check Gmail only if the thread has changed.
            var shown: [ThreadMessage] = []
            if let stored = await storedThread(key) {
                guard !Task.isCancelled, selectedThreadKey == key else { return }
                shown = stored.messages
                openThread = OpenThread(key: key, subject: thread.subject, messages: stored.messages, isLoading: false)
                if stored.isCurrent { return }
            }
            let messages = await loadThread(key)
            guard !Task.isCancelled, selectedThreadKey == key else { return }
            // Offline or failed: keep what's shown. Unchanged: don't disturb the open view.
            if messages.isEmpty && !shown.isEmpty { return }
            if !shown.isEmpty && Self.sameConversation(shown, messages) { return }
            openThread = OpenThread(key: key, subject: thread.subject, messages: messages, isLoading: false)
        }
    }

    /// Same messages in the same state (a label change elsewhere doesn't redraw the open conversation).
    nonisolated static func sameConversation(_ a: [ThreadMessage], _ b: [ThreadMessage]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.id == $1.id && $0.isDraft == $1.isDraft }
    }

    #if PERF || DEBUG
    /// Profiling/tests: shows an arbitrary conversation.
    func debugOpen(key: String, subject: String, messages: [ThreadMessage]) {
        selectedThreadKey = key
        openThread = OpenThread(key: key, subject: subject, messages: messages, isLoading: false)
    }
    #endif

    /// The thread Esc last closed: j/k and Return carry on from it.
    private(set) var lastClosedKey: String?

    /// What Esc does now, in order: a panel, the delete-forever question, the sender details, then the email
    /// (back to the list, or closed). The composer and text fields take Esc themselves before any of this.
    enum EscapeAction: Equatable { case none, closeSpamMenu, closePanel, cancelEmptyTrash, cancelDeleteForever, closeDetails, backToList, closeThread }

    var escapeAction: EscapeAction {
        if spamMenu != nil { return .closeSpamMenu }
        if openPanel != nil { return .closePanel }
        if emptyTrashRequest != nil { return .cancelEmptyTrash }
        if deleteForeverRequest != nil { return .cancelDeleteForever }
        if detailsMessageId != nil { return .closeDetails }
        if showsListReader { return .backToList }
        if openThread != nil, layout == .sideBySide { return .closeThread }
        return .none
    }

    @discardableResult
    func handleEscape() -> Bool {
        switch escapeAction {
        case .none: return false
        case .closeSpamMenu: closeSpamMenu()
        case .closePanel: closePanel()
        case .cancelEmptyTrash: cancelEmptyTrash()
        case .cancelDeleteForever: cancelDeleteForever()
        case .closeDetails: closeDetails()
        case .backToList: backToList()
        case .closeThread:
            lastClosedKey = selectedThreadKey
            closeThread()
        }
        return true
    }

    func closeThread() {
        conversation = nil
        listReaderOpen = false
        if composer != nil { collapseComposer() }
        threadLoadTask?.cancel()
        selectedThreadKey = nil
        openThread = nil
    }

    /// Conversations opened lately, decoded (reopening one is instant). Keyed by thread; kept small.
    @ObservationIgnored private var recentThreads: [String: (historyId: String, messages: [ThreadMessage])] = [:]
    @ObservationIgnored private var recentOrder: [String] = []
    private static let recentLimit = 8

    private func remember(_ key: String, historyId: String, _ messages: [ThreadMessage]) {
        recentThreads[key] = (historyId, messages)
        recentOrder.removeAll { $0 == key }
        recentOrder.append(key)
        while recentOrder.count > Self.recentLimit { recentThreads[recentOrder.removeFirst()] = nil }
    }

    /// The conversation as last loaded, from memory or this Mac's cache, and whether it's still current (Gmail's
    /// history id for the thread hasn't moved since).
    func storedThread(_ key: String) async -> (messages: [ThreadMessage], isCurrent: Bool)? {
        guard let thread = cachedThread(key), !DemoData.isDemo(thread.accountEmail) else { return nil }
        let current = thread.historyId
        if let hit = recentThreads[key] { return (hit.messages, hit.historyId == current) }
        let account = thread.accountEmail, threadId = thread.threadId
        let opens = openChoices(key)
        guard let stored = await Task.detached(priority: .userInitiated, operation: { () -> (String, [ThreadMessage])? in
            guard let remote = ThreadBodyCache.load(account: account, threadId: threadId) else { return nil }
            return (remote.historyId ?? "", Self.messages(from: remote, account: account, opening: opens))
        }).value, !stored.1.isEmpty else { return nil }
        remember(key, historyId: stored.0, stored.1)
        return (stored.1, stored.0 == current)
    }

    /// Messages this thread opens with besides the newest and the unread: the ones opened here before.
    private func openChoices(_ key: String) -> Set<String> {
        Set((conversationChoices[key] ?? [:]).filter(\.value).keys)
    }

    /// Decodes a thread, and cleans (and, for mail read as text, splits) only the messages that open with it: the
    /// newest, the unread and any opened before. The rest are done when they're opened, off the main thread.
    nonisolated static func messages(from remote: GmailThread, account: String, opening: Set<String>) -> [ThreadMessage] {
        // Each message decodes on its own (in parallel: a long thread is megabytes of base64 and MIME).
        let raw = remote.messages ?? []
        let slots = UnsafeMutableBufferPointer<ThreadMessage?>.allocate(capacity: raw.count)
        slots.initialize(repeating: nil)
        defer { slots.deallocate() }
        nonisolated(unsafe) let out = slots
        DispatchQueue.concurrentPerform(iterations: raw.count) { out[$0] = ThreadMessage(gmail: raw[$0], me: account) }
        let messages = slots.compactMap { $0 }
        let lastId = messages.last?.id
        let opened = messages.filter { $0.id == lastId || $0.isUnread || opening.contains($0.id) }.compactMap(\.bodyHTML)
        DispatchQueue.concurrentPerform(iterations: opened.count) { warm(opened[$0]) }
        return messages
    }

    /// Cleans an HTML body ahead of showing it (cached by the sanitizer), freeing the parser's scratch at once.
    nonisolated static func warm(_ html: String) {
        autoreleasepool {
            let prepared = HTMLSanitizer.prepared(html)
            if !prepared.isDesigned(bulk: false) || prepared.isConversational { _ = HTMLSanitizer.split(prepared.html) }
        }
    }

    /// Gets messages of the open thread ready to show (off the main thread), before they open.
    func prepareBodies(_ ids: [String]) async {
        let wanted = Set(ids)
        let bodies = (openThread?.messages ?? []).filter { wanted.contains($0.id) }.compactMap(\.bodyHTML)
        guard !bodies.isEmpty else { return }
        // Several at once (each body is independent; the sanitizer's caches are thread-safe).
        await Task.detached(priority: .userInitiated) {
            DispatchQueue.concurrentPerform(iterations: bodies.count) { Self.warm(bodies[$0]) }
        }.value
    }

    /// Messages of a thread, oldest first. Demo threads come from DemoData; real ones from Gmail (format=full),
    /// kept on this Mac for next time.
    func loadThread(_ key: String, quiet: Bool = false) async -> [ThreadMessage] {
        guard let thread = cachedThread(key) else { return [] }
        if DemoData.isDemo(thread.accountEmail) {
            return demoMessages(thread)
        }
        let account = thread.accountEmail
        let opens = openChoices(key)
        do {
            #if DEBUG
            let t0 = CACurrentMediaTime()
            #endif
            let remote = try await GmailClient(email: account).thread(id: thread.threadId, format: "full")
            #if DEBUG
            Self.loadStages = [("fetch format=full", Int((CACurrentMediaTime() - t0) * 1000))]
            #endif
            // Decode and parse off the main thread, and save for next time there too.
            let messages = await Task.detached(priority: .userInitiated) {
                #if DEBUG
                let d0 = CACurrentMediaTime()
                defer { AppModel.loadStages += [("decode + prepare the open ones", Int((CACurrentMediaTime() - d0) * 1000))] }
                #endif
                ThreadBodyCache.save(remote, account: account)
                return Self.messages(from: remote, account: account, opening: opens)
            }.value
            if !messages.isEmpty { remember(key, historyId: remote.historyId ?? "", messages) }
            recordPeople(remote.messages ?? [], account: account)
            return messages
        } catch is CancellationError {
            return []
        } catch let error as URLError where error.code == .cancelled {
            // Moving on to another thread cancels this load; not an error.
            return []
        } catch AuthError.signedOut {
            setNeedsReauth(true, for: account)
            return []
        } catch {
            if !Task.isCancelled, !quiet { report("Couldn\u{2019}t open that conversation", error) }
            return []
        }
    }

    // MARK: - Conversation

    /// Which messages of the open thread are expanded, which folded groups are unrolled, and the n/p focus.
    /// Lasts while the thread is open; reopening starts from the defaults.
    struct ConversationState: Equatable {
        var threadKey: String
        var expanded: Set<String>
        /// Messages whose full view has been built at least once (kept, so collapsing and reopening is instant).
        var materialized: Set<String>
        var revealedGroups: Set<String> = []
        var focused: String?
        /// Message ids seen so far (new ones, like a just-sent reply, open on arrival).
        var known: Set<String>
    }

    private(set) var conversation: ConversationState?

    /// What each thread should look like next time: messages you opened or closed (by thread), and messages that
    /// have been read here (demo mail has no server to remember it). Kept across launches.
    @ObservationIgnored private var conversationChoices: [String: [String: Bool]] =
        LaunchMode.current.inMemory ? [:]
            : (AppDefaults.store.dictionary(forKey: "ConversationChoices") as? [String: [String: Bool]] ?? [:])
    @ObservationIgnored private var readMessages: Set<String> =
        LaunchMode.current.inMemory ? [] : Set(AppDefaults.store.stringArray(forKey: "ReadMessages") ?? [])

    private func rememberChoice(_ expanded: Bool, for ids: [String]) {
        guard let key = conversation?.threadKey else { return }
        var choices = conversationChoices[key] ?? [:]
        for id in ids { choices[id] = expanded }
        conversationChoices[key] = choices
        if !LaunchMode.current.inMemory { AppDefaults.store.set(conversationChoices, forKey: "ConversationChoices") }
    }

    private func markRead(_ ids: [String]) {
        let new = Set(ids).subtracting(readMessages)
        guard !new.isEmpty else { return }
        readMessages.formUnion(new)
        if !LaunchMode.current.inMemory { AppDefaults.store.set(Array(readMessages), forKey: "ReadMessages") }
    }

    /// Unread for layout purposes: not yet read here either.
    private func isUnreadHere(_ message: ThreadMessage) -> Bool { message.isUnread && !readMessages.contains(message.id) }

    /// The rows to show for the open thread.
    var conversationItems: [ConversationLayout.Item] {
        openThread.map(conversationItems(for:)) ?? []
    }

    /// The rows for a given thread. A thread that's on its way out (crossfading while another opens) gets its own
    /// default layout, so its rows always index into its own messages.
    func conversationItems(for thread: OpenThread) -> [ConversationLayout.Item] {
        let ids = thread.messages.map(\.id)
        guard let state = conversation, state.threadKey == thread.key else {
            let open = ConversationLayout.defaultExpanded(thread.messages.map { ($0.id, $0.isUnread) })
            return ConversationLayout.items(ids: ids, expanded: open, revealedGroups: [])
        }
        return ConversationLayout.items(ids: ids, expanded: state.expanded, revealedGroups: state.revealedGroups)
    }

    /// Brings the conversation state in line with the open thread's messages (called when they change).
    func syncConversation() {
        guard let thread = openThread, !thread.messages.isEmpty else { return }
        let ids = thread.messages.map(\.id)
        if conversation?.threadKey != thread.key {
            // The newest and the unread open; then whatever you opened or closed here before.
            var open = ConversationLayout.defaultExpanded(thread.messages.map { ($0.id, isUnreadHere($0)) })
            for (id, expanded) in conversationChoices[thread.key] ?? [:] where ids.contains(id) {
                if expanded { open.insert(id) } else { open.remove(id) }
            }
            conversation = ConversationState(threadKey: thread.key, expanded: open, materialized: open,
                                             focused: ids.last, known: Set(ids))
            // Shown now, so read: they won't open on their own next time.
            markRead(thread.messages.filter(\.isUnread).map(\.id))
            return
        }
        let new = ids.filter { !(conversation?.known.contains($0) ?? true) }
        guard !new.isEmpty else { return }
        conversation?.known.formUnion(new)
        conversation?.expanded.formUnion(new)
        conversation?.materialized.formUnion(new)
    }

    func isExpanded(_ id: String) -> Bool { conversation?.expanded.contains(id) ?? true }
    func isMaterialized(_ id: String) -> Bool { conversation?.materialized.contains(id) ?? true }

    /// First step of expanding: build the message's full view (still closed), so the reveal can measure it.
    func prepareExpansion(_ id: String) { conversation?.materialized.insert(id) }

    func setExpanded(_ id: String, _ expanded: Bool) {
        guard conversation != nil else { return }
        if expanded {
            conversation?.materialized.insert(id)
            conversation?.expanded.insert(id)
        } else {
            conversation?.expanded.remove(id)
        }
        conversation?.focused = id
        rememberChoice(expanded, for: [id])
    }

    func revealEarlier(_ groupId: String) { conversation?.revealedGroups.insert(groupId) }

    /// ⇧E: expand everything, or collapse back to the defaults if everything is already open.
    func toggleExpandAll() {
        guard let thread = openThread, conversation != nil else { return }
        let ids = Set(thread.messages.map(\.id))
        if conversation?.expanded == ids {
            let defaults = ConversationLayout.defaultExpanded(thread.messages.map { ($0.id, isUnreadHere($0)) })
            conversation?.expanded = defaults
            // Back to the defaults: forget this thread's choices.
            if let key = conversation?.threadKey { conversationChoices[key] = nil }
            rememberChoice(true, for: [])
        } else {
            conversation?.expanded = ids
            conversation?.materialized.formUnion(ids)
            conversation?.revealedGroups = Set(ids)
            rememberChoice(true, for: Array(ids))
        }
    }

    /// Before ⇧E opens everything: every body cleaned off the main thread, so they open together without a stall.
    func prepareToggleExpandAll() async {
        guard let thread = openThread else { return }
        let ids = thread.messages.map(\.id)
        if conversation?.expanded == Set(ids) { return }
        await prepareBodies(ids)
    }

    /// n / p: move the focus marker between visible messages.
    func moveConversationFocus(by step: Int) {
        guard let thread = openThread, conversation != nil else { return }
        let order = ConversationLayout.focusable(conversationItems).map { thread.messages[$0].id }
        guard !order.isEmpty else { return }
        let current = conversation?.focused.flatMap { order.firstIndex(of: $0) } ?? order.count - 1
        conversation?.focused = order[min(max(current + step, 0), order.count - 1)]
    }

    var focusedMessageId: String? { conversation?.focused }

    /// The message whose From / To / Cc details are showing (click the sender's name; Esc closes).
    private(set) var detailsMessageId: String?
    func toggleDetails(_ id: String) { detailsMessageId = detailsMessageId == id ? nil : id }
    func closeDetails() { detailsMessageId = nil }

    // MARK: - Search

    /// Bumped whenever the store saves, so caches built from SwiftData (like search) know to rebuild.
    private(set) var dataVersion = 0
    @ObservationIgnored private var saveObserver: NSObjectProtocol?

    /// The search line's text; nil when search is closed.
    private(set) var searchQuery: String?
    /// The query the list filters by: follows `searchQuery` after a short pause in typing.
    private(set) var appliedSearch: String?

    /// How many threads the list is showing (the heading's count), reported by the list.
    private(set) var listCount = 0
    func reportListCount(_ count: Int) { if listCount != count { listCount = count } }

    /// The list has scrolled (rows are passing under the List heading).
    private(set) var listScrolled = false
    func reportListScrolled(_ scrolled: Bool) { if listScrolled != scrolled { listScrolled = scrolled } }

    /// The list's heading: the mailbox's name ("Inbox", a label's name), or "Search".
    var mailboxTitle: String {
        if isSearchActive { return "Search" }
        guard let mailbox = selection else { return "" }
        switch mailbox {
        case .unified(let id):
            return LabelCatalog.displayName(for: id, fallback: id)
        case .account(let email, let id):
            let key = MailLabel.key(email, id)
            let name = (try? context.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == key })).first?.name)
            return LabelCatalog.displayName(for: id, fallback: name ?? id)
        }
    }
    private var searchDebounce: Task<Void, Never>?
    /// Threads Gmail returned for the last submitted query (real accounts), shown alongside local matches.
    private(set) var remoteSearchKeys: Set<String> = []
    private(set) var isSearchingRemote = false

    var isSearchActive: Bool { !(appliedSearch ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

    func openSearch() { if searchQuery == nil { searchQuery = "" } }

    func closeSearch() {
        searchDebounce?.cancel()
        searchQuery = nil
        appliedSearch = nil
        remoteSearchKeys = []
    }

    static let searchDebounceDelay: Duration = .milliseconds(120)

    func setSearchQuery(_ text: String, immediately: Bool = false) {
        searchQuery = text
        if text.trimmingCharacters(in: .whitespaces).isEmpty { remoteSearchKeys = [] }
        searchDebounce?.cancel()
        if immediately || text.isEmpty {
            appliedSearch = text
            return
        }
        searchDebounce = Task {
            try? await Task.sleep(for: Self.searchDebounceDelay)
            guard !Task.isCancelled else { return }
            appliedSearch = searchQuery
        }
    }

    /// Enter: ask Gmail too (real accounts only), with its full query syntax.
    func submitSearch() {
        guard let query = searchQuery?.trimmingCharacters(in: .whitespaces), !query.isEmpty else { return }
        let accounts = ((try? context.fetch(FetchDescriptor<MailAccount>())) ?? []).map(\.email).filter { !DemoData.isDemo($0) }
        guard !accounts.isEmpty else { return }
        isSearchingRemote = true
        Task {
            defer { isSearchingRemote = false }
            var keys = Set<String>()
            for email in accounts {
                do {
                    let ids = try await sync.syncThreads(for: email, labelId: nil, query: query, maxResults: syncMaxResults)
                    keys.formUnion(ids.map { MailThread.key(email, $0) })
                    if let limit = syncLimit, ids.count >= limit { showListNote("Showing the first \(limit) from Gmail") }
                } catch {
                    report("Gmail search didn\u{2019}t work this time", error)
                }
            }
            if searchQuery?.trimmingCharacters(in: .whitespaces) == query { remoteSearchKeys = keys }
        }
    }

    // MARK: - Triage

    /// What the gesture asked for: E / swipe right, or # / swipe left.
    enum TriageKind: Equatable { case archive, delete, spam }

    /// What that means for this thread: in the Inbox E archives; out of it (Archive) E brings it back; in Trash
    /// E restores and # deletes it for good (after a confirmation).
    enum TriageAction: String, Codable, Equatable {
        case archive, moveToInbox, trash, restore, deleteForever, spam, notSpam

        static func resolve(_ kind: TriageKind, labels: [String]) -> TriageAction {
            let trashed = labels.contains("TRASH"), spam = labels.contains("SPAM")
            switch kind {
            case .spam: return spam ? .notSpam : .spam
            // In Spam, E is Not Spam (back to the Inbox).
            case .archive where spam: return .notSpam
            case .archive: return trashed ? .restore : (labels.contains("INBOX") ? .archive : .moveToInbox)
            // In Trash or Spam, # deletes for good (after asking).
            case .delete: return trashed || spam ? .deleteForever : .trash
            }
        }

        /// The labels after the action.
        func labels(from previous: [String]) -> [String] {
            switch self {
            case .archive: previous.filter { $0 != "INBOX" }
            case .moveToInbox: previous.contains("INBOX") ? previous : previous + ["INBOX"]
            case .trash: previous.filter { $0 != "INBOX" && $0 != "STARRED" } + ["TRASH"]
            case .restore: previous.filter { $0 != "TRASH" } + (previous.contains("INBOX") ? [] : ["INBOX"])
            case .deleteForever: []
            // From Trash too: it leaves Trash (in one place only, never both).
            case .spam: previous.filter { $0 != "INBOX" && $0 != "SPAM" && $0 != "TRASH" } + ["SPAM"]
            case .notSpam: previous.filter { $0 != "SPAM" } + (previous.contains("INBOX") ? [] : ["INBOX"])
            }
        }

        var pastTense: String {
            switch self {
            case .archive: "Archived"
            case .moveToInbox: "Moved to Inbox"
            case .trash: "Deleted"
            case .restore: "Restored"
            case .deleteForever: "Deleted forever"
            case .spam: "Marked as spam"
            case .notSpam: "Not spam, back in the Inbox"
            }
        }

        /// The swipe / icon words for a gesture on a thread with these labels.
        static func title(_ kind: TriageKind, labels: [String]) -> String {
            switch resolve(kind, labels: labels) {
            case .archive: "Archive"
            case .moveToInbox: "Move to Inbox"
            case .trash: "Delete"
            case .restore: "Restore"
            case .deleteForever: "Delete forever"
            case .spam: "Mark Spam"
            case .notSpam: "Not Spam"
            }
        }
    }

    /// The action E / # (or a swipe) would take on a thread.
    func triageAction(_ kind: TriageKind, for key: String) -> TriageAction {
        _ = dataVersion
        return TriageAction.resolve(kind, labels: cachedThread(key)?.labelIds ?? ["INBOX"])
    }

    /// The open thread's labels (followed as the store changes).
    var openThreadLabels: [String] {
        _ = dataVersion
        return openThread.flatMap { cachedThread($0.key)?.labelIds } ?? ["INBOX"]
    }

    /// Trash: deleting for good waits for a yes.
    private(set) var deleteForeverRequest: String?

    func confirmDeleteForever() {
        guard let key = deleteForeverRequest else { return }
        deleteForeverRequest = nil
        guard let thread = cachedThread(key) else { return }
        if selectedThreadKey == key { closeThread() }
        if DemoData.isDemo(thread.accountEmail) {
            context.delete(thread)
            try? context.save()
            showListNote("Deleted forever")
            return
        }
        let email = thread.accountEmail, threadId = thread.threadId
        Task {
            if let check = fullAccessCheck {
                guard await check(email) else { return }
            } else {
                guard await ensureFullMailAccess(email) else { return }
            }
            do {
                try await makeWriter(email).deleteThread(id: threadId)
                if let thread = cachedThread(key) { context.delete(thread); try? context.save() }
                showListNote("Deleted forever")
            } catch {
                report("Couldn\u{2019}t delete that conversation for good", error)
            }
        }
    }

    func cancelDeleteForever() { deleteForeverRequest = nil }

    // MARK: Empty Trash / Empty Spam

    /// "Permanently delete N emails?" waiting for a yes: the count (Gmail's whole Trash or Spam, not just what's synced).
    private(set) var emptyTrashRequest: Int?
    /// The folder being emptied: "TRASH" or "SPAM".
    private(set) var emptyingLabel = "TRASH"
    /// "Trash" or "Spam", for the button, the question and "… is empty".
    var emptyingFolderName: String { emptyingLabel == "SPAM" ? "Spam" : "Trash" }
    /// While emptying: "Deleting 300 of 1,200".
    private(set) var emptyTrashProgress: (done: Int, total: Int)?
    /// "Trash is empty", shown briefly in the panel before it folds away.
    private(set) var emptyTrashFinished = false

    /// Trash is the open list (not a search over it).
    var isTrashOpen: Bool { selection?.labelId == "TRASH" && !isSearchActive }

    /// Trash or Spam is the open list: the folder an Empty button can clear (nil otherwise).
    var emptiableFolderOpen: String? {
        guard !isSearchActive, let label = selection?.labelId, label == "TRASH" || label == "SPAM" else { return nil }
        return label
    }

    /// The accounts the open Trash covers (one, or all of them in All accounts).
    private var trashAccounts: [String] {
        if let email = selection?.accountEmail { return [email] }
        return ((try? context.fetch(FetchDescriptor<MailAccount>())) ?? []).map(\.email)
    }

    /// Counts what's in Trash (from Gmail for real accounts), then asks.
    func requestEmptyTrash() { requestEmpty("TRASH") }

    /// Counts what's in Spam, then asks.
    func requestEmptySpam() { requestEmpty("SPAM") }

    /// Counts what's in Trash or Spam (from Gmail for real accounts), then asks.
    func requestEmpty(_ label: String) {
        emptyingLabel = label
        let name = emptyingFolderName
        Task {
            var total = 0
            for email in trashAccounts {
                if DemoData.isDemo(email) {
                    let token = MailThread.token(label)
                    total += (try? context.fetchCount(FetchDescriptor<MailThread>(predicate: #Predicate {
                        $0.accountEmail == email && $0.labelTokens.contains(token) }))) ?? 0
                } else if let info = try? await GmailClient(email: email).label(id: label) {
                    total += info.messagesTotal ?? 0
                }
            }
            if total == 0 { showListNote("\(name) is already empty") } else { emptyTrashRequest = total }
        }
    }

    func cancelEmptyTrash() { emptyTrashRequest = nil }

    /// Deletes everything in Trash (or Spam) for good: Gmail in batches of up to 1000 (asking once for full mail
    /// access), then the local copies. Demo accounts just clear locally.
    func confirmEmptyTrash() {
        guard let total = emptyTrashRequest else { return }
        emptyTrashRequest = nil
        let label = emptyingLabel, name = emptyingFolderName
        Task {
            var done = 0
            emptyTrashProgress = (0, total)
            defer { emptyTrashProgress = nil }
            for email in trashAccounts {
                if !DemoData.isDemo(email) {
                    guard await ensureFullMailAccess(email) else { return }
                    let client = GmailClient(email: email)
                    do {
                        var ids: [String] = []
                        var page: String?
                        repeat {
                            let list = try await client.listMessageIds(query: "in:\(label.lowercased())", pageToken: page)
                            ids += (list.messages ?? []).map(\.id)
                            page = list.nextPageToken
                        } while page != nil
                        for start in stride(from: 0, to: ids.count, by: 1000) {
                            let batch = Array(ids[start..<min(start + 1000, ids.count)])
                            try await client.batchDelete(messageIds: batch)
                            done += batch.count
                            emptyTrashProgress = (min(done, total), total)
                        }
                    } catch {
                        report("Couldn\u{2019}t empty \(name)", error, retry: false)
                        return
                    }
                }
                let token = MailThread.token(label)
                let trashed = (try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate {
                    $0.accountEmail == email && $0.labelTokens.contains(token) }))) ?? []
                if let key = selectedThreadKey, trashed.contains(where: { $0.key == key }) { closeThread() }
                trashed.forEach(context.delete)
                try? context.save()
            }
            emptyTrashProgress = nil
            emptyTrashFinished = true
            try? await Task.sleep(for: .seconds(1.8))
            emptyTrashFinished = false
        }
    }

    // MARK: Mark Spam

    /// The Mark Spam menu (⌘!): the thread, and who could be blocked with it.
    struct SpamMenu: Equatable {
        let threadKey: String
        /// The sender's address and domain (nil while they're looked up, or when there's no one to block).
        var address: String?
        var domain: String?
        /// Which row is highlighted (0 Mark Spam, 1 block sender, 2 block domain).
        var highlighted = 0

        enum Choice: Equatable { case spam, blockSender(String), blockDomain(String) }

        var choices: [Choice] {
            var rows: [Choice] = [.spam]
            if let address { rows.append(.blockSender(address)) }
            if let domain { rows.append(.blockDomain(domain)) }
            return rows
        }
    }

    private(set) var spamMenu: SpamMenu?

    /// The Empty Trash / Delete forever card is up (asking, deleting, or saying it's done).
    var isTrashCardShowing: Bool {
        emptyTrashRequest != nil || emptyTrashProgress != nil || emptyTrashFinished || deleteForeverRequest != nil
    }

    /// A centred popup is open (Settings, Mark Spam, the Trash card): the window behind softens.
    var isModalOpen: Bool { openPanel == .settings || spamMenu != nil || isTrashCardShowing }

    /// Clicking the backdrop or Esc: closes whichever popup is asking (not a delete already under way).
    func closeModal() {
        if spamMenu != nil { closeSpamMenu() }
        else if emptyTrashRequest != nil { cancelEmptyTrash() }
        else if deleteForeverRequest != nil { cancelDeleteForever() }
        else if openPanel == .settings { closePanel() }
    }

    /// The list row under the pointer (not observed: only read when a key is pressed).
    @ObservationIgnored private(set) var hoveredListKey: String?
    /// The row under the pointer, observed (only the rules between rows read it: they fade beside it).
    private(set) var litListKey: String?

    func reportListHover(_ key: String, _ inside: Bool) {
        if inside { hoveredListKey = key } else if hoveredListKey == key { hoveredListKey = nil }
        if litListKey != hoveredListKey { litListKey = hoveredListKey }
        if inside { prefetch(key) }
    }

    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    private static let prefetchDelay: Duration = .milliseconds(400)

    /// Resting on a row a moment loads its conversation in the background (into memory and this Mac's cache), so
    /// opening it is instant. Quiet: a failure here shows nothing.
    func prefetch(_ key: String) {
        prefetchTask?.cancel()
        guard key != selectedThreadKey, let thread = cachedThread(key), !DemoData.isDemo(thread.accountEmail),
              !thread.isDeleted else { return }
        prefetchTask = Task {
            try? await Task.sleep(for: Self.prefetchDelay)
            guard !Task.isCancelled, hoveredListKey == key, key != selectedThreadKey else { return }
            if let stored = await storedThread(key), stored.isCurrent { return }
            guard !Task.isCancelled else { return }
            _ = await loadThread(key, quiet: true)
        }
    }

    /// What ⌘! acts on: the row under the pointer (when the list is showing), else the open or selected email.
    var spamTarget: String? {
        if !showsListReader, let key = hoveredListKey, cachedThread(key) != nil { return key }
        return openThread?.key ?? selectedThreadKey
    }

    /// Shared free-mail providers: blocking the whole domain would block everyone on it.
    static let freeMailDomains: Set<String> = [
        "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "msn.com", "yahoo.com", "ymail.com",
        "rocketmail.com", "icloud.com", "me.com", "mac.com", "aol.com", "proton.me", "protonmail.com", "pm.me",
        "gmx.com", "gmx.net", "mail.com", "zoho.com", "yandex.com", "yandex.ru", "fastmail.com", "hey.com",
        "comcast.net", "att.net", "verizon.net", "sbcglobal.net", "qq.com", "163.com", "126.com",
        "hotmail.co.uk", "yahoo.co.uk", "btinternet.com", "web.de", "orange.fr", "free.fr", "libero.it",
    ]

    /// The domain worth offering to block (none for a free-mail provider or a missing address).
    static func blockableDomain(of address: String) -> String? {
        guard address.contains("@"), let domain = address.split(separator: "@").last.map({ $0.lowercased() }),
              !domain.isEmpty, !freeMailDomains.contains(domain) else { return nil }
        return domain
    }

    /// ⌘! on the open (or selected) thread: opens the menu. In Spam it goes straight back to the Inbox.
    func openSpamMenu(for requested: String? = nil) {
        guard let key = requested ?? openThread?.key ?? selectedThreadKey, let thread = cachedThread(key) else { return }
        if thread.labelIds.contains("SPAM") {
            requestTriage(.spam, key)
            return
        }
        spamMenu = SpamMenu(threadKey: key)
        Task {
            guard let address = await senderAddress(of: thread), spamMenu?.threadKey == key else { return }
            spamMenu?.address = address
            spamMenu?.domain = Self.blockableDomain(of: address)
        }
    }

    func closeSpamMenu() { spamMenu = nil }

    func moveSpamHighlight(by step: Int) {
        guard let menu = spamMenu else { return }
        spamMenu?.highlighted = min(max(menu.highlighted + step, 0), menu.choices.count - 1)
    }

    func highlightSpamRow(_ index: Int) { spamMenu?.highlighted = index }

    func chooseSpam(_ choice: SpamMenu.Choice? = nil) {
        guard let menu = spamMenu else { return }
        let choice = choice ?? menu.choices[min(menu.highlighted, menu.choices.count - 1)]
        spamMenu = nil
        switch choice {
        case .spam: requestTriage(.spam, menu.threadKey)
        case .blockSender(let address): requestTriage(.spam, menu.threadKey, block: address)
        case .blockDomain(let domain): requestTriage(.spam, menu.threadKey, block: "@" + domain)
        }
    }

    /// The newest message's sender that isn't me: from the open conversation, demo scripts, or Gmail's headers.
    private func senderAddress(of thread: MailThread) async -> String? {
        let me = thread.accountEmail.lowercased()
        func pick(_ messages: [ThreadMessage]) -> String? {
            messages.reversed().first { !$0.isFromMe && $0.fromDetail.address.lowercased() != me }?
                .fromDetail.address.lowercased()
        }
        if let open = openThread, open.key == thread.key, let address = pick(open.messages) { return address }
        if DemoData.isDemo(thread.accountEmail) { return pick(demoMessages(thread)) }
        let id = thread.threadId, email = thread.accountEmail
        guard let full = try? await GmailClient(email: email).thread(id: id) else { return nil }
        return (full.messages ?? []).reversed()
            .compactMap { EmailContact.list($0.header("From")).first?.address.lowercased() }
            .first { $0 != me }
    }

    /// The last block (demo accounts only note it; nothing is sent for them).
    private(set) var lastBlocked: String?

    /// Blocks a sender or domain with a Gmail filter (their new mail skips the Inbox). Asks once for Gmail's
    /// settings permission; without it the conversation is still spam, and a note says why it isn't blocked.
    private func blockSender(_ from: String, account email: String) {
        lastBlocked = from
        let who = from.hasPrefix("@") ? String(from.dropFirst()) : from
        guard !DemoData.isDemo(email) else { showListNote("Marked as spam, and blocked \(who)"); return }
        Task {
            let declined = "Marked as spam. Blocking \(who) needs one more Gmail permission, which wasn\u{2019}t given"
            guard await ensureScope(OAuthConfig.settingsScope, for: email, declined: declined) else { return }
            do {
                try await GmailClient(email: email).createSpamFilter(from: from)
                showListNote("Marked as spam, and blocked \(who)")
            } catch {
                report("Marked as spam, but couldn\u{2019}t block \(who)", error, retry: false)
            }
        }
    }

    /// Asks Google for an extra scope (on top of what's granted) the first time it's needed.
    private func ensureScope(_ scope: String, for email: String, declined: String) async -> Bool {
        if await TokenProvider.shared.grants(scope, for: email) { return true }
        do {
            let result = try await GoogleOAuth.signIn(loginHint: email, extraScopes: [scope])
            guard result.email == email, result.tokens.grants(scope) else {
                showListNote(declined)
                return false
            }
            try await TokenProvider.shared.store(result.tokens, for: email)
            return true
        } catch {
            showListNote(declined)
            return false
        }
    }

    /// Permanent delete needs Gmail's full mail scope. The first time, ask Google for it (on top of what's
    /// granted) in the browser; if it's declined, say so and do nothing.
    private func ensureFullMailAccess(_ email: String) async -> Bool {
        if await TokenProvider.shared.grants(OAuthConfig.fullMailScope, for: email) { return true }
        do {
            let result = try await GoogleOAuth.signIn(loginHint: email, extraScopes: [OAuthConfig.fullMailScope])
            guard result.email == email, result.tokens.grants(OAuthConfig.fullMailScope) else {
                showListNote("Deleting for good needs full Gmail access, which wasn\u{2019}t given")
                return false
            }
            try await TokenProvider.shared.store(result.tokens, for: email)
            return true
        } catch {
            report("Deleting for good needs full Gmail access", error)
            return false
        }
    }

    /// An archive/delete still inside its undo window. Gmail is told when the window ends.
    struct PendingTriage: Codable, Equatable {
        let action: TriageAction
        let threadKey: String
        let previousLabels: [String]
        let wasOpen: Bool
        /// Mark Spam and block: the Gmail filter's From ("ann@example.com", or "@example.com" for a domain).
        var block: String? = nil
    }

    private(set) var pendingTriage: PendingTriage?
    /// A short muted note at the bottom of the list ("Search is coming soon").
    private(set) var listNote: String?
    private var triageTask: Task<Void, Never>?
    /// A sync ran while an archive/delete was waiting (its counts came from the server).
    private var syncedDuringTriage = false
    private var noteTask: Task<Void, Never>?

    /// Archive (remove from Inbox) or delete (to Trash) right away in the cache; Gmail follows after the undo window.
    /// `next` is the thread to select if this one was open.
    func triage(_ kind: TriageKind, _ key: String, next: String?, block: String? = nil) {
        guard let thread = cachedThread(key) else { return }
        let previous = thread.labelIds
        let action = TriageAction.resolve(kind, labels: previous)
        // Pressing e/# again on a thread that's already leaving does nothing.
        if let pending = pendingTriage, pending.threadKey == key,
           TriageAction.resolve(kind, labels: pending.previousLabels) == pending.action { return }
        if action == .deleteForever {
            deleteForeverRequest = key
            return
        }
        commitPendingTriage()
        syncedDuringTriage = false
        let wasOpen = selectedThreadKey == key
        let labels = action.labels(from: previous)
        let wasInInbox = previous.contains("INBOX"), inInbox = labels.contains("INBOX")
        adjustInboxUnread(thread, adding: !wasInInbox && inInbox && thread.isUnread,
                          removing: wasInInbox && !inInbox && thread.isUnread)
        thread.setLabels(labels)
        try? context.save()
        pendingTriage = PendingTriage(action: action, threadKey: key, previousLabels: previous, wasOpen: wasOpen,
                                      block: action == .spam ? block : nil)
        if wasOpen {
            if let next { showThread(next) } else { closeThread() }
        }
        triageTask = Task {
            try? await Task.sleep(for: Self.triageUndoWindow)
            guard !Task.isCancelled else { return }
            commitPendingTriage()
        }
    }

    /// Archive / delete asked for from the reading pane: the list slides the card out (and picks the next thread)
    /// when it shows the thread; otherwise it's triaged directly.
    struct TriageRequest: Equatable {
        let id = UUID()
        let kind: TriageKind
        let threadKey: String
        var block: String? = nil
    }
    private(set) var triageRequest: TriageRequest?

    func requestTriageOfOpenThread(_ kind: TriageKind) {
        guard let key = openThread?.key ?? selectedThreadKey else { return }
        requestTriage(kind, key)
    }

    /// The list slides the card out (and picks the next thread) when it shows it; otherwise it's triaged directly.
    func requestTriage(_ kind: TriageKind, _ key: String, block: String? = nil) {
        let request = TriageRequest(kind: kind, threadKey: key, block: block)
        triageRequest = request
        DispatchQueue.main.async { [weak self] in
            guard let self, self.triageRequest == request else { return }
            self.triageRequest = nil
            self.triage(kind, key, next: nil, block: block)
        }
    }

    /// The list took the request (it runs the slide-out and triage itself).
    func takeTriageRequest(_ request: TriageRequest) {
        if triageRequest == request { triageRequest = nil }
    }

    func undoTriage() {
        guard let pending = pendingTriage, let thread = cachedThread(pending.threadKey) else { return }
        triageTask?.cancel()
        pendingTriage = nil
        let wasInInbox = thread.labelIds.contains("INBOX"), backInInbox = pending.previousLabels.contains("INBOX")
        thread.setLabels(pending.previousLabels)
        // Counts always carry the waiting change (a sync re-applies it), so undo always takes it back.
        adjustInboxUnread(thread, adding: !wasInInbox && backInInbox && thread.isUnread,
                          removing: wasInInbox && !backInInbox && thread.isUnread)
        try? context.save()
        if pending.wasOpen { showThread(pending.threadKey) }
    }

    /// A sync brings Gmail's unread count, which hasn't heard of a delete/archive still in its undo window. The
    /// change shows here already, so it's applied to the fresh count again (one count, always matching the list).
    func reapplyPendingToCounts(account email: String) {
        guard let pending = pendingTriage, let thread = cachedThread(pending.threadKey),
              thread.accountEmail == email, thread.isUnread else { return }
        let wasInInbox = pending.previousLabels.contains("INBOX"), inInbox = thread.labelIds.contains("INBOX")
        adjustInboxUnread(thread, adding: !wasInInbox && inInbox, removing: wasInInbox && !inInbox)
    }

    /// Once Gmail has the change, its own Inbox count is read again so the two can't drift.
    private func reconcileInboxCount(_ email: String) {
        guard !DemoData.isDemo(email) else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard pendingTriage == nil, let label = try? await makeWriter(email).label(id: "INBOX"),
                  let unread = label.threadsUnread else { return }
            let key = MailLabel.key(email, "INBOX")
            guard let inbox = try? context.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == key })).first,
                  inbox.unreadCount != unread else { return }
            inbox.unreadCount = unread
            try? context.save()
        }
    }

    static let savedTriageKey = "PendingTriageAtQuit"

    /// Quitting inside the undo window: there's no time to reach Gmail, so the change is kept for the next launch.
    func saveTriageForQuit(_ defaults: UserDefaults = .standard) {
        guard let pending = pendingTriage, let data = try? JSONEncoder().encode(pending) else { return }
        defaults.set(data, forKey: Self.savedTriageKey)
    }

    /// Sends a change saved at quit (the cache already shows it).
    func commitTriageSavedAtQuit(_ defaults: UserDefaults = .standard) {
        guard let data = defaults.data(forKey: Self.savedTriageKey) else { return }
        defaults.removeObject(forKey: Self.savedTriageKey)
        guard let pending = try? JSONDecoder().decode(PendingTriage.self, from: data) else { return }
        pendingTriage = pending
        commitPendingTriage()
    }

    private func commitPendingTriage() {
        guard let pending = pendingTriage else { return }
        triageTask?.cancel()
        pendingTriage = nil
        guard let thread = cachedThread(pending.threadKey) else { return }
        if let block = pending.block { blockSender(block, account: thread.accountEmail) }
        guard !DemoData.isDemo(thread.accountEmail) else { return }
        let client = makeWriter(thread.accountEmail)
        let id = thread.threadId, email = thread.accountEmail
        let key = pending.threadKey
        Task {
            do {
                switch pending.action {
                case .archive: try await client.modifyThread(id: id, add: [], remove: ["INBOX"])
                case .moveToInbox: try await client.modifyThread(id: id, add: ["INBOX"], remove: [])
                case .trash: try await client.trashThread(id: id)
                case .restore:
                    try await client.untrashThread(id: id)
                    try await client.modifyThread(id: id, add: ["INBOX"], remove: [])
                case .deleteForever: break
                case .spam:
                    if pending.previousLabels.contains("TRASH") { try await client.untrashThread(id: id) }
                    try await client.modifyThread(id: id, add: ["SPAM"], remove: ["INBOX"])
                case .notSpam: try await client.modifyThread(id: id, add: ["INBOX"], remove: ["SPAM"])
                }
                reconcileInboxCount(email)
            } catch {
                // Put it back where it was (re-fetched: it may have been removed meanwhile).
                guard let thread = cachedThread(key) else { return }
                let wasInInbox = thread.labelIds.contains("INBOX"), backInInbox = pending.previousLabels.contains("INBOX")
                thread.setLabels(pending.previousLabels)
                adjustInboxUnread(thread, adding: !wasInInbox && backInInbox && thread.isUnread,
                                  removing: wasInInbox && !backInInbox && thread.isUnread)
                try? context.save()
                report("Couldn\u{2019}t update that conversation in Gmail, so it\u{2019}s back where it was", error)
            }
        }
    }

    /// Whether a thread is starred (re-read whenever the store saves, so views follow it).
    func isStarred(_ key: String) -> Bool {
        _ = dataVersion
        return cachedThread(key)?.isStarred ?? false
    }

    func toggleStar(_ key: String) {
        guard let thread = cachedThread(key) else { return }
        let starred = !thread.isStarred
        let previous = thread.labelIds
        thread.setLabels(starred ? previous + ["STARRED"] : previous.filter { $0 != "STARRED" })
        try? context.save()
        syncLabels(thread, previous: previous, add: starred ? ["STARRED"] : [], remove: starred ? [] : ["STARRED"])
    }

    func toggleUnread(_ key: String) {
        guard let thread = cachedThread(key) else { return }
        setUnread(!thread.isUnread, thread: thread)
    }

    private func setUnread(_ unread: Bool, thread: MailThread) {
        guard thread.isUnread != unread else { return }
        let previous = thread.labelIds
        if previous.contains("INBOX") {
            if unread { adjustInboxUnread(thread, adding: true) } else { adjustInboxUnread(thread, removing: true) }
        }
        thread.setLabels(unread ? previous + ["UNREAD"] : previous.filter { $0 != "UNREAD" })
        try? context.save()
        syncLabels(thread, previous: previous, add: unread ? ["UNREAD"] : [], remove: unread ? [] : ["UNREAD"])
    }

    /// Tells Gmail about a label change already made in the cache; rolls it back if Gmail says no.
    private func syncLabels(_ thread: MailThread, previous: [String], add: [String], remove: [String]) {
        guard !DemoData.isDemo(thread.accountEmail) else { return }
        let client = makeWriter(thread.accountEmail)
        let id = thread.threadId
        let key = thread.key
        Task {
            do {
                try await client.modifyThread(id: id, add: add, remove: remove)
            } catch {
                guard let thread = cachedThread(key) else { return }
                let wasUnread = thread.isUnread
                thread.setLabels(previous)
                if previous.contains("INBOX"), wasUnread != thread.isUnread {
                    adjustInboxUnread(thread, adding: thread.isUnread, removing: !thread.isUnread)
                }
                try? context.save()
                report("Couldn\u{2019}t update that conversation in Gmail", error)
            }
        }
    }

    private func adjustInboxUnread(_ thread: MailThread, adding: Bool = false, removing: Bool = false) {
        guard adding || removing else { return }
        let labelKey = MailLabel.key(thread.accountEmail, "INBOX")
        guard let inbox = try? context.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == labelKey })).first
        else { return }
        inbox.unreadCount = max(0, inbox.unreadCount + (adding ? 1 : 0) - (removing ? 1 : 0))
    }

    /// Shows a quiet note under the list for a few seconds.
    func showListNote(_ text: String) {
        listNote = text
        noteTask?.cancel()
        noteTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            listNote = nil
        }
    }

    func showKeyLegend() { openSettings(.shortcuts) }

    // MARK: - Composing

    /// The inline reply/forward in the reading pane, if one is open.
    private(set) var composer: Composer? {
        didSet {
            // A new message opened over the stacked list goes back to the list when it's sent or put away.
            if oldValue?.isNewMessage == true, composer?.isNewMessage != true, composeOpenedListReader {
                composeOpenedListReader = false
                listReaderOpen = false
            }
        }
    }

    // MARK: - Layout

    enum Layout: String, CaseIterable, Identifiable {
        /// The list beside the reading pane.
        case sideBySide
        /// Cards stacked full width; an email opens over the whole area, with a back arrow.
        case list
        var id: String { rawValue }
    }

    var layout: Layout = Layout(rawValue: AppDefaults.store.string(forKey: "Layout") ?? "") ?? .sideBySide {
        didSet {
            AppDefaults.store.set(layout.rawValue, forKey: "Layout")
            listReaderOpen = false
            composeOpenedListReader = false
        }
    }

    /// List layout: an email (or a new message) is open over the list.
    private(set) var listReaderOpen = false
    @ObservationIgnored private var composeOpenedListReader = false

    var showsListReader: Bool {
        layout == .list && listReaderOpen && (openThread != nil || composer?.isNewMessage == true)
    }

    /// A click or Return on a card: in the list layout this also opens the email over the list.
    func openFromList(_ key: String) {
        showThread(key)
        cueListRow(nil)
        if layout == .list { listReaderOpen = true }
    }

    /// List layout: the row that shows the selection fill. Rows have no lasting selection fill; the one you came back
    /// from glows briefly, and j/k show where you are while you move with them.
    private(set) var listCueKey: String?
    @ObservationIgnored private var listCueTask: Task<Void, Never>?

    /// `fadeAfter` nil keeps the cue until something else clears it (the pointer, opening an email).
    func cueListRow(_ key: String?, fadeAfter: Duration? = nil) {
        listCueTask?.cancel()
        if listCueKey != key { listCueKey = key }
        guard key != nil, let fadeAfter else { return }
        listCueTask = Task { [weak self] in
            try? await Task.sleep(for: fadeAfter)
            guard !Task.isCancelled, let self else { return }
            self.listCueKey = nil   // the row animates the fade (Motion.listCueFade)
        }
    }

    /// The back arrow (or Esc, ⌘[): the list again, where it was, the card still selected.
    func backToList() {
        if composer?.isNewMessage == true { collapseComposer() }
        detailsMessageId = nil
        listReaderOpen = false
        cueListRow(selectedThreadKey, fadeAfter: .milliseconds(400))
    }
    /// A just-sent message still inside its undo window.
    private(set) var pendingSend: PendingSend?
    /// Undo send: a sent message waits this long, here on this Mac, before it goes to Gmail (tests shorten it).
    static let undoSendSeconds = 10
    nonisolated(unsafe) static var undoWindow: Duration = .seconds(undoSendSeconds)
    /// Archive/delete stay undoable a little longer (swipes are easy to make by accident).
    nonisolated(unsafe) static var triageUndoWindow: Duration = .seconds(8)

    private var pendingSendTask: Task<Void, Never>?
    private var undoSnapshot: Composer?
    private var draftSaveTask: Task<Void, Never>?
    /// Demo mode: replies sent this session, and each thread's original last date (its script's anchor).
    /// Demo mode: what you've sent, kept across relaunches.
    private var demoOutbox = DemoOutbox.load()

    /// Opens the composer for the open thread: restores its saved draft if there is one, otherwise starts fresh.
    /// `messageId` answers or forwards that message instead of the newest (from its own Reply / Forward).
    func startComposer(_ mode: Composer.Mode, on messageId: String? = nil) {
        if mode == .new { return startNewMessage() }
        // Wait for the messages: recipients and threading headers come from them.
        guard let open = openThread, !open.isLoading, !open.messages.isEmpty, let thread = cachedThread(open.key) else { return }
        if let composer, composer.threadKey == open.key {
            // An untouched composer gives way to a different reply / forward; anything written stays.
            guard messageId != nil, !composer.hasContent,
                  composer.mode != mode || composer.targetMessageId != messageId else { return }
            discardComposer()
        } else if messageId == nil, let restored = restoreDraft(for: thread, open: open) {
            composer = restored
            return
        }
        let made = makeComposer(mode, thread: thread, open: open, targetId: messageId)
        composer = made
        if mode == .forward { carryAttachments(of: made, from: open) }
    }

    /// A forward carries the forwarded message's attachments (downloaded first when needed).
    private func carryAttachments(of composer: Composer, from open: OpenThread) {
        let source = open.messages.first { $0.id == composer.targetMessageId }
            ?? open.messages.last(where: { $0.messageIdHeader != nil }) ?? open.messages.last
        guard let attachments = source?.attachments, !attachments.isEmpty else { return }
        let threadKey = open.key
        Task {
            for attachment in attachments {
                guard self.composer === composer,
                      let file = try? await attachmentFile(attachment, threadKey: threadKey),
                      let copy = try? Self.keepAttachment(file, named: attachment.filename) else { continue }
                guard self.composer === composer else { return }
                if !composer.attachments.contains(where: { $0.lastPathComponent == copy.lastPathComponent }) {
                    composer.attachments.append(copy)
                }
            }
        }
    }

    /// A new message in the reading pane: restores the saved new-message draft, or starts blank from the
    /// current mailbox's account (or the first account).
    func startNewMessage() {
        if composer?.isNewMessage == true { return }
        if layout == .list, !listReaderOpen {
            listReaderOpen = true
            composeOpenedListReader = true
        }
        if composer != nil { collapseComposer() }
        let accounts = ((try? context.fetch(FetchDescriptor<MailAccount>(sortBy: [SortDescriptor(\.addedAt)]))) ?? [])
            .filter { !$0.isHidden }
        let saved = draft(for: Composer.newMessageKey)
        let account = saved.map(\.accountEmail).flatMap { email in accounts.first { $0.email == email } }
            ?? selection?.accountEmail.flatMap { email in accounts.first { $0.email == email } }
            ?? accounts.first
        guard let account else { return }
        let composer = Composer(threadKey: Composer.newMessageKey, accountEmail: account.email, mode: .new, subject: "",
                                inReplyTo: nil, references: nil, quotedText: nil, to: [], cc: [],
                                body: signatureBody(for: account.email))
        if let saved {
            composer.toText = saved.toText
            composer.ccText = saved.ccText
            composer.subject = saved.subject
            composer.replaceBody((try? JSONDecoder().decode(RichText.self, from: saved.bodyData)) ?? RichText())
            composer.attachments = saved.attachmentPaths.map { URL(fileURLWithPath: $0) }
        }
        self.composer = composer
    }

    func setComposerSubject(_ subject: String) {
        guard let composer, composer.subject != subject else { return }
        composer.subject = subject
        composerDidChange()
    }

    /// New message only: sends from the next account.
    func cycleComposerAccount() {
        guard let composer, composer.isNewMessage else { return }
        let accounts = ((try? context.fetch(FetchDescriptor<MailAccount>(sortBy: [SortDescriptor(\.addedAt)]))) ?? [])
            .filter { !$0.isHidden }.map(\.email)
        guard let index = accounts.firstIndex(of: composer.accountEmail), accounts.count > 1 else { return }
        composer.syncBody()
        let next = Composer(threadKey: composer.threadKey, accountEmail: accounts[(index + 1) % accounts.count], mode: .new,
                            subject: composer.subject, inReplyTo: nil, references: nil, quotedText: nil, to: [], cc: [],
                            body: composer.body, attachments: composer.attachments)
        next.toText = composer.toText
        next.ccText = composer.ccText
        self.composer = next
        composerDidChange()
    }

    /// Esc: closes the composer but keeps the draft.
    func collapseComposer() {
        guard let composer else { return }
        draftSaveTask?.cancel()
        composer.syncBody()
        if let draftId = composer.gmailDraftMessageId {
            deleteDraft(composer.threadKey)
            if composer.hasContent { updateGmailDraft(composer, messageId: draftId) }
        } else if !composer.hasContent {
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
            composer.syncBody()
            saveDraft(composer)
        }
    }

    /// Replaces the body (drafts, tests); the editor reloads it.
    func setComposerBody(_ body: RichText) {
        guard let composer, composer.body != body else { return }
        composer.replaceBody(body)
        composerDidChange()
    }

    /// The editor's text changed: only the cheap "has text" flag updates now; the body syncs on autosave/send/close.
    func composerEdited(hasText: Bool) {
        composer?.setHasBodyText(hasText)
        composerDidChange()
    }

    func setComposerRecipients(to: String? = nil, cc: String? = nil) {
        guard let composer else { return }
        if let to { composer.toText = to }
        if let cc { composer.ccText = cc }
        composerDidChange()
    }

    func showRecipientFields() { composer?.showsFields = true }

    // MARK: - Unsubscribe

    enum UnsubscribeState: Equatable { case confirming, working, done, failed }

    /// By sender: asking, working, done or failed this session. Done ones are also remembered across launches.
    private(set) var unsubscribeStates: [String: UnsubscribeState] = [:]
    @ObservationIgnored private var unsubscribedSenders =
        Set(AppDefaults.store.stringArray(forKey: "UnsubscribedSenders") ?? [])

    private func unsubscribeKey(_ message: ThreadMessage) -> String {
        (message.fromContact?.address ?? message.from).lowercased()
    }

    func unsubscribeState(for message: ThreadMessage) -> UnsubscribeState? {
        let key = unsubscribeKey(message)
        return unsubscribeStates[key] ?? (unsubscribedSenders.contains(key) ? .done : nil)
    }

    func askToUnsubscribe(_ message: ThreadMessage) { unsubscribeStates[unsubscribeKey(message)] = .confirming }
    func cancelUnsubscribe(_ message: ThreadMessage) { unsubscribeStates[unsubscribeKey(message)] = nil }

    /// After the user confirms: RFC 8058 one-click POST, else an email to the list's address through Gmail, else
    /// the list's page in the browser. Demo accounts pretend, with no network.
    func unsubscribe(_ message: ThreadMessage, threadKey: String) async {
        guard let method = message.unsubscribe?.method, let account = cachedThread(threadKey)?.accountEmail else { return }
        let key = unsubscribeKey(message)
        unsubscribeStates[key] = .working
        var succeeded = true
        if DemoData.isDemo(account) {
            try? await Task.sleep(for: .milliseconds(700))
        } else {
            switch method {
            case .oneClick(let url):
                let session = URLSession(configuration: .ephemeral)
                let response = try? await session.data(for: ListUnsubscribe.oneClickRequest(url)).1 as? HTTPURLResponse
                succeeded = response.map { (200..<300).contains($0.statusCode) } ?? false
            case .mail(let address, let subject, let body):
                let mail = MIMEMessage(from: senderContact(for: account).headerValue,
                                       to: [EmailContact(name: "", address: address)], subject: subject,
                                       plainText: body, html: RichText.escape(body))
                succeeded = (try? await GmailClient(email: account).send(raw: mail.raw, threadId: nil)) != nil
            case .page(let url):
                NSWorkspace.shared.open(url)
            }
        }
        unsubscribeStates[key] = succeeded ? .done : .failed
        if succeeded {
            unsubscribedSenders.insert(key)
            AppDefaults.store.set(Array(unsubscribedSenders), forKey: "UnsubscribedSenders")
        }
    }

    // MARK: - Received attachments

    /// A local file for an attachment: the bundled sample (demo), or downloaded once into the cache.
    func attachmentFile(_ attachment: MessageAttachment, threadKey: String) async throws -> URL {
        if let name = attachment.bundledName {
            let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
            guard let url = Bundle.main.url(forResource: base, withExtension: ext) else { throw CocoaError(.fileNoSuchFile) }
            return url
        }
        guard let messageId = attachment.gmailMessageId else { throw CocoaError(.fileNoSuchFile) }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Attachments/\(messageId)/\((attachment.gmailAttachmentId ?? attachment.id).filter { $0.isLetter || $0.isNumber }.prefix(24))",
                                     isDirectory: true)
        let file = folder.appendingPathComponent(attachment.filename.replacingOccurrences(of: "/", with: "-"))
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let data: Data
        if let inline = attachment.inlineData, let bytes = Data(base64URLEncoded: inline) {
            data = bytes   // small parts arrive with the message
        } else {
            guard let attachmentId = attachment.gmailAttachmentId, let account = cachedThread(threadKey)?.accountEmail
            else { throw CocoaError(.fileNoSuchFile) }
            data = try await GmailClient(email: account).attachment(messageId: messageId, attachmentId: attachmentId)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }

    /// Saves a received attachment to Downloads (a new name if one's taken) and says so quietly.
    func saveAttachmentToDownloads(_ attachment: MessageAttachment, threadKey: String) async {
        do {
            let file = try await attachmentFile(attachment, threadKey: threadKey)
            guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
            let destination = AttachmentLayout.availableName(attachment.filename, in: downloads)
            try FileManager.default.copyItem(at: file, to: destination)
            showListNote("Saved \(destination.lastPathComponent) to Downloads")
        } catch {
            report("Couldn\u{2019}t save \(attachment.filename)", error)
        }
    }

    /// Each account gets an Archive mailbox in the sidebar (a local entry; Gmail has no Archive label).
    func ensureArchiveMailboxes() {
        let accounts = ((try? context.fetch(FetchDescriptor<MailAccount>())) ?? []).map(\.email)
        for email in accounts {
            let key = MailLabel.key(email, LabelCatalog.archive)
            let exists = ((try? context.fetchCount(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == key }))) ?? 0) > 0
            if !exists {
                context.insert(MailLabel(accountEmail: email, labelId: LabelCatalog.archive, name: "Archive",
                                         isSystem: true, unreadCount: 0))
            }
            let pitchesKey = MailLabel.key(email, LabelCatalog.pitches)
            if ((try? context.fetchCount(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == pitchesKey }))) ?? 0) == 0 {
                context.insert(MailLabel(accountEmail: email, labelId: LabelCatalog.pitches, name: "Pitches",
                                         isSystem: true, unreadCount: 0))
            }
            // Spam sits beside Trash (Gmail lists it; demo accounts and older caches may not have it yet).
            let spamKey = MailLabel.key(email, "SPAM")
            if ((try? context.fetchCount(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == spamKey }))) ?? 0) == 0 {
                context.insert(MailLabel(accountEmail: email, labelId: "SPAM", name: "Spam", isSystem: true, unreadCount: 0))
            }
        }
        if context.hasChanges { try? context.save() }
    }

    // MARK: - Remote images

    /// Load images in email: ask each time (default), always, or never. Senders listed in `alwaysImageDomains`
    /// always load. Persisted.
    enum ImagePolicy: String, CaseIterable { case ask, always, never }

    // Tests and stress runs start from the defaults, not the settings of whoever runs them.
    private(set) var imagePolicy = LaunchMode.current.inMemory ? .ask
        : ImagePolicy(rawValue: AppDefaults.store.string(forKey: "ImagePolicy") ?? "") ?? .ask
    private(set) var alwaysImageDomains = LaunchMode.current.inMemory ? []
        : Set(AppDefaults.store.stringArray(forKey: "AlwaysImageDomains") ?? [])

    func setImagePolicy(_ policy: ImagePolicy) {
        imagePolicy = policy
        if !LaunchMode.current.inMemory { AppDefaults.store.set(policy.rawValue, forKey: "ImagePolicy") }
    }

    func alwaysLoadImages(from domain: String) {
        alwaysImageDomains.insert(domain.lowercased())
        saveImageDomains()
    }

    func stopAlwaysLoadingImages(from domain: String) {
        alwaysImageDomains.remove(domain.lowercased())
        saveImageDomains()
    }

    private func saveImageDomains() {
        if !LaunchMode.current.inMemory { AppDefaults.store.set(alwaysImageDomains.sorted(), forKey: "AlwaysImageDomains") }
    }

    /// Whether a message from this sender opens with its images loaded.
    func loadsImages(from domain: String?) -> Bool {
        switch imagePolicy {
        case .always: true
        case .never: false
        case .ask: domain.map { alwaysImageDomains.contains($0.lowercased()) } ?? false
        }
    }

    // MARK: - Sender avatars

    /// Round initials beside each sender (list, cards, open email). On unless turned off in Settings › Layout.
    /// Designed emails (newsletters, receipts) on a sheet warmed a little toward the paper; "See original" per email.
    private(set) var warmsNewsletters = AppDefaults.store.object(forKey: "WarmsNewsletters") as? Bool ?? true

    func setWarmsNewsletters(_ on: Bool) {
        warmsNewsletters = on
        if !LaunchMode.current.inMemory { AppDefaults.store.set(on, forKey: "WarmsNewsletters") }
    }

    private(set) var showsAvatars = LaunchMode.current.inMemory ? true
        : AppDefaults.store.object(forKey: "ShowsAvatars") as? Bool ?? true

    func setShowsAvatars(_ on: Bool) {
        showsAvatars = on
        if !LaunchMode.current.inMemory { AppDefaults.store.set(on, forKey: "ShowsAvatars") }
    }

    // MARK: - Account colours

    /// Each account's colour (an index into Theme.accountColors), saved; accounts without one take the next in order.
    private(set) var accountColorChoices: [String: Int] = LaunchMode.current.inMemory ? [:]
        : (AppDefaults.store.dictionary(forKey: "AccountColors") as? [String: Int]) ?? [:]

    func accountColorIndex(_ email: String) -> Int {
        if let chosen = accountColorChoices[email] { return chosen }
        return accountOrder.firstIndex(of: email) ?? 0
    }

    /// Every account's address, oldest first (read once per store change: each list row's dot asks).
    @ObservationIgnored private var accountOrderMemo: (version: Int, all: [String], visible: [String])?

    private var accountOrder: [String] { accountsInOrder().all }

    private func accountsInOrder() -> (all: [String], visible: [String]) {
        let version = dataVersion
        if let memo = accountOrderMemo, memo.version == version { return (memo.all, memo.visible) }
        let accounts = (try? context.fetch(FetchDescriptor<MailAccount>(sortBy: [SortDescriptor(\.addedAt)]))) ?? []
        let result = (all: accounts.map(\.email), visible: accounts.filter { !$0.isHidden }.map(\.email))
        accountOrderMemo = (version, result.all, result.visible)
        return result
    }

    func setAccountColor(_ index: Int, for email: String) {
        accountColorChoices[email] = index
        if !LaunchMode.current.inMemory { AppDefaults.store.set(accountColorChoices, forKey: "AccountColors") }
    }

    // MARK: - Drafting a reply

    /// "Draft reply": idle, writing (streamed into the editor, or held while you choose), or waiting for
    /// Replace / Add below when the reply already has words.
    enum ReplyDraftState: Equatable { case idle, drafting, choosing }
    private(set) var replyDraftState: ReplyDraftState = .idle
    @ObservationIgnored var replyDrafter: ReplyDrafting = AppleReplyDrafter()
    @ObservationIgnored private var replyDraftTask: Task<Void, Never>?
    @ObservationIgnored private var heldDraft = ""

    /// The button shows for a reply or forward in a conversation, when Apple's model can run here.
    var canDraftReply: Bool {
        guard let composer, !composer.isNewMessage, openThread?.key == composer.threadKey else { return false }
        return replyDrafter.isAvailable
    }

    /// Writes a draft from the conversation: into an empty reply as it comes, or held for Replace / Add below.
    func draftReply() {
        guard replyDraftState == .idle, let composer, let open = openThread, open.key == composer.threadKey else { return }
        composer.syncBody()
        let request = replyDraftRequest(open, account: composer.accountEmail)
        let before = composer.body
        let streamsIn = !composer.hasBodyText
        replyDraftState = .drafting
        heldDraft = ""
        replyDraftTask = Task {
            var text = ""
            do {
                for try await partial in replyDrafter.draft(request) {
                    guard !Task.isCancelled, self.composer === composer else { break }
                    text = partial
                    if streamsIn { composer.replaceBody(Self.body(draft: text, keeping: before, addBelow: false)) }
                }
            } catch {
                report("Couldn\u{2019}t draft a reply", error, retry: false)
            }
            guard self.composer === composer else { replyDraftState = .idle; return }
            let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if streamsIn {
                // The finished draft as one undoable step from the empty reply.
                if !draft.isEmpty {
                    composer.undoBodyOnNextLoad = before
                    composer.replaceBody(Self.body(draft: draft, keeping: before, addBelow: false))
                } else {
                    composer.replaceBody(before)
                }
                replyDraftState = .idle
                composerDidChange()
            } else if draft.isEmpty || Task.isCancelled {
                replyDraftState = .idle
            } else {
                heldDraft = draft
                replyDraftState = .choosing
            }
        }
    }

    /// Esc or a second click while it writes: keeps what's there so far.
    func stopDraftingReply() {
        replyDraftTask?.cancel()
        replyDraftTask = nil
        if replyDraftState == .choosing { replyDraftState = .idle }
    }

    /// The reply had words: put the draft in their place, or under them. Undoable as one step.
    func applyHeldDraft(addBelow: Bool) {
        guard replyDraftState == .choosing, let composer else { return }
        composer.syncBody()
        composer.undoBodyOnNextLoad = composer.body
        composer.replaceBody(Self.body(draft: heldDraft, keeping: composer.body, addBelow: addBelow))
        heldDraft = ""
        replyDraftState = .idle
        composerDidChange()
    }

    func dismissHeldDraft() { heldDraft = ""; replyDraftState = .idle }

    /// The draft's words, keeping the signature (quiet runs) at the end; below the words already there if asked.
    static func body(draft: String, keeping current: RichText, addBelow: Bool) -> RichText {
        let signature = current.runs.filter(\.quiet)
        var runs: [RichText.Run] = []
        if addBelow {
            let written = current.runs.filter { !$0.quiet }
            runs += written
            if !RichText(runs: written).isBlank { runs.append(.init(text: "\n\n")) }
        }
        runs.append(.init(text: draft))
        return RichText(runs: runs + signature)
    }

    /// The latest few messages (trimmed) and the name to sign with.
    private func replyDraftRequest(_ open: OpenThread, account: String) -> ReplyDraftRequest {
        let messages = open.messages.filter { !$0.isDraft }.suffix(ReplyDraftRequest.messageLimit).map { message in
            ReplyDraftRequest.Message(from: message.isFromMe ? "Me" : message.fromDetail.displayName, date: message.date,
                                      text: message.paragraphs.joined(separator: "\n\n"))
        }
        let name = (try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == account })).first?.displayName) ?? ""
        let first = name.split(separator: " ").first.map(String.init) ?? ""
        return ReplyDraftRequest(messages: Array(messages), signOff: first.isEmpty ? "me" : first)
    }

    // MARK: - Unread count

    /// Unread conversations in the Inbox (Gmail's own count, kept current locally as mail is read or archived):
    /// one account's, or every account's for the unified Inbox.
    static func inboxUnread(_ labels: [MailLabel], account: String? = nil) -> Int {
        labels.filter { $0.labelId == "INBOX" && (account == nil || $0.accountEmail == account) }
            .reduce(0) { $0 + $1.unreadCount }
    }

    /// The Inbox's unread count on the Dock icon. On unless turned off in Settings › Layout.
    private(set) var showsDockBadge = AppDefaults.store.object(forKey: "ShowsDockBadge") as? Bool ?? true

    func setShowsDockBadge(_ on: Bool) {
        showsDockBadge = on
        if !LaunchMode.current.inMemory { AppDefaults.store.set(on, forKey: "ShowsDockBadge") }
    }

    /// "14" on the Dock icon, or nothing (0, or turned off).
    static func dockBadge(unread: Int, enabled: Bool) -> String? {
        enabled && unread > 0 ? (unread > 999 ? "999+" : "\(unread)") : nil
    }

    // MARK: - Pitches

    /// Cold pitches go to their own Pitches mailbox beside the Inbox (on this Mac only). On unless turned off.
    private(set) var sortsPitches = LaunchMode.current.inMemory ? true
        : AppDefaults.store.object(forKey: "SortsPitches") as? Bool ?? true

    func setSortsPitches(_ on: Bool) {
        sortsPitches = on
        if !LaunchMode.current.inMemory { AppDefaults.store.set(on, forKey: "SortsPitches") }
        if on { sortPitches() }
        if !on, selection?.labelId == LabelCatalog.pitches { select(scopeInbox) }
    }

    @ObservationIgnored private var pitchBook = PitchBook.load()
    /// The Inbox conversations that are pitches (observed: the Inbox and Pitches lists follow it).
    private(set) var pitchKeys: Set<String> = []
    @ObservationIgnored private var pitchTask: Task<Void, Never>?
    /// Apple's model in the app; tests and stress runs use the phrase scorer (fast and the same every time).
    @ObservationIgnored var pitchModelAllowed = !LaunchMode.current.inMemory

    /// Tests: stop sorting before the store closes.
    func stopBackgroundWork() {
        pitchTask?.cancel(); pitchTask = nil
        draftSaveTask?.cancel(); draftSaveTask = nil
        replyDraftTask?.cancel(); replyDraftTask = nil
        prefetchTask?.cancel(); prefetchTask = nil
        assistantTask?.cancel(); assistantTask = nil
        assistantAskTask?.cancel(); assistantAskTask = nil
    }

    /// Inbox or Pitches is open, and Pitches is on: the list's top shows the two as tabs.
    var showsInboxTabs: Bool {
        sortsPitches && !isSearchActive && ["INBOX", LabelCatalog.pitches].contains(selection?.labelId ?? "")
    }

    /// Which way the last tab switch went (1: towards Pitches, -1: back to the Inbox, 0: not a tab switch).
    private(set) var tabDirection = 0

    /// Inbox ⇄ Pitches, for the same account (or all accounts).
    func switchInboxTab(to labelId: String) {
        guard let current = selection, current.labelId != labelId else { return }
        tabDirection = labelId == LabelCatalog.pitches ? 1 : -1
        switch current {
        case .unified: select(.unified(labelId: labelId))
        case .account(let email, _): select(.account(email: email, labelId: labelId))
        }
    }

    func isPitch(_ key: String) -> Bool { sortsPitches && pitchKeys.contains(key) }

    /// The Inbox's number, everywhere it shows (sidebar, tab, Dock): Gmail's unread count, less unread pitches and
    /// unread mail not sorted yet (so a pitch never flashes in it before it's sorted). Just pitches: no number.
    func inboxUnreadShown(_ labels: [MailLabel], account: String? = nil) -> Int {
        let shown = labels.filter { !hiddenAccounts.contains($0.accountEmail) }
        return max(0, Self.inboxUnread(shown, account: account) - unreadPitches(account: account) - unreadUnsorted(account: account))
    }

    /// Unread Inbox conversations still waiting to be sorted.
    func unreadUnsorted(account: String? = nil) -> Int {
        guard sortsPitches else { return 0 }
        return counted("unsorted", account) {
            let token = MailThread.token("INBOX")
            let unread = (try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate {
                $0.isUnread && $0.labelTokens.contains(token) }))) ?? []
            return unread.filter { (account == nil || $0.accountEmail == account) && !hiddenAccounts.contains($0.accountEmail)
                && pitchVerdictsKnown[$0.key] == nil }.count
        }
    }

    // The counts every row, heading, tab and the Dock ask for, worked out once per change (not once per ask):
    // valid while the store, the sorting and the hidden accounts are as they were.
    @ObservationIgnored private var countMemo: [String: Int] = [:]
    @ObservationIgnored private var countMemoStamp: [Int] = []

    private func counted(_ name: String, _ account: String?, _ compute: () -> Int) -> Int {
        // Reading these also makes the asking view follow them.
        let stamp = [dataVersion, pitchKeys.hashValue, pitchVerdictsKnown.count, hiddenAccounts.hashValue, sortsPitches ? 1 : 0]
        if stamp != countMemoStamp { countMemo = [:]; countMemoStamp = stamp }
        let key = name + "|" + (account ?? "*")
        if let value = countMemo[key] { return value }
        let value = compute()
        countMemo[key] = value
        return value
    }

    /// Which conversations have been sorted (observed, so the count follows as sorting goes).
    private(set) var pitchVerdictsKnown: [String: Bool] = [:]

    /// Unread pitches (they come off the Inbox's count): one account's, or all.
    func unreadPitches(account: String? = nil) -> Int {
        guard sortsPitches else { return 0 }
        return counted("pitches", account) {
            pitchKeys.compactMap(cachedThread).filter {
                $0.isUnread && $0.labelIds.contains("INBOX") && (account == nil || $0.accountEmail == account)
                    && !hiddenAccounts.contains($0.accountEmail)
            }.count
        }
    }

    private func refreshPitchKeys() {
        let keys = Set(pitchBook.verdicts.filter { $0.value.isPitch }.keys)
        if keys != pitchKeys { pitchKeys = keys }
        let known = pitchBook.verdicts.mapValues(\.isPitch)
        if known != pitchVerdictsKnown { pitchVerdictsKnown = known }
    }

    /// Looks at Inbox conversations not seen yet, in the background, one at a time. First contacts only: a
    /// conversation he has replied in, a sender he writes to, and newsletters never count.
    /// Under tests, sorting runs only when a test asks (each test closes its store; a sort left running would read it).
    @ObservationIgnored var sortsPitchesInTests = false

    func sortPitches() {
        if case .testing = LaunchMode.current, !sortsPitchesInTests { return }
        guard sortsPitches, pitchTask == nil else { return }
        let token = MailThread.token("INBOX")
        let inbox = (try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.labelTokens.contains(token) },
                                                                     sortBy: [SortDescriptor(\.lastDate, order: .reverse)]))) ?? []
        let unseen = inbox.filter { pitchBook.verdicts[$0.key] == nil && !hiddenAccounts.contains($0.accountEmail) }
            .prefix(40).map(\.key)
        guard !unseen.isEmpty else { return }
        let useModel = pitchModelAllowed
        // Holds the model weakly: if it goes away (tests), the sorting stops rather than reading a closed store.
        pitchTask = Task { [weak self] in
            for key in unseen {
                guard !Task.isCancelled, let input = await self?.pitchInput(key) else { continue }
                let verdict = await Task.detached(priority: .utility) {
                    await PitchClassifier.classify(input, useModel: useModel)
                }.value
                guard let self else { return }
                pitchBook.verdicts[key] = verdict
                refreshPitchKeys()
            }
            self?.pitchBook.save()
            self?.pitchTask = nil
        }
    }

    /// What the classifier reads: the first message's sender, subject and words. Nil when there's nothing to decide.
    private func pitchInput(_ key: String) async -> PitchClassifier.Input? {
        guard let thread = cachedThread(key) else { return nil }
        // Replied in, or more than a first message: a conversation, not a pitch.
        if thread.lastFromMe || thread.messageCount > 2 {
            return PitchClassifier.Input(senderName: "", senderAddress: "", subject: "", body: "", isBulk: false,
                                         isKnownSender: true)
        }
        let messages = DemoData.isDemo(thread.accountEmail) ? demoMessages(thread) : await loadThread(key)
        guard let first = messages.first(where: { !$0.isFromMe }) else { return nil }
        let address = first.fromDetail.address.lowercased()
        let name = first.fromDetail.displayName
        let known = messages.contains { $0.isFromMe } || hasWritten(to: name, address: address)
            || pitchBook.trusted.contains(address)
        if pitchBook.pitchers.contains(address) {
            return PitchClassifier.Input(senderName: name, senderAddress: address, subject: thread.subject,
                                         body: "", isBulk: false, isKnownSender: false).forcedPitch
        }
        return PitchClassifier.Input(senderName: name, senderAddress: address, subject: thread.subject,
                                     body: String(first.paragraphs.joined(separator: "\n\n").prefix(PitchClassifier.bodyLimit)),
                                     isBulk: first.unsubscribe != nil, isKnownSender: known)
    }

    /// He has sent mail to them before (a Sent conversation with them in it).
    private func hasWritten(to name: String, address: String) -> Bool {
        guard !name.isEmpty else { return false }
        let token = MailThread.token("SENT")
        let sent = (try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate {
            $0.labelTokens.contains(token) && $0.participants.contains(name) }))) ?? []
        return !sent.isEmpty
    }

    /// "Move to Pitches" / "Not a pitch": files it, and remembers the sender for next time.
    func setPitch(_ key: String, _ pitch: Bool) {
        guard let thread = cachedThread(key) else { return }
        let before = pitchBook
        let source: PitchClassifier.Source = .rules
        pitchBook.verdicts[key] = PitchClassifier.Verdict(isPitch: pitch, confidence: 1, source: source)
        let sender = pitchSender(thread)
        if let sender {
            if pitch { pitchBook.pitchers.insert(sender); pitchBook.trusted.remove(sender) }
            else { pitchBook.trusted.insert(sender); pitchBook.pitchers.remove(sender) }
            // Their other conversations follow.
            for (other, verdict) in pitchBook.verdicts where other != key && verdict.isPitch != pitch {
                if let t = cachedThread(other), pitchSender(t) == sender {
                    pitchBook.verdicts[other] = PitchClassifier.Verdict(isPitch: pitch, confidence: 1, source: .rules)
                }
            }
        }
        pitchBook.save()
        refreshPitchKeys()
        if openThread?.key == key, selection?.labelId == (pitch ? "INBOX" : LabelCatalog.pitches) { closeThread() }
        let move = PitchMove(toPitches: pitch)
        pitchMove = move
        pitchUndoBook = before
        Task {
            try? await Task.sleep(for: .seconds(6))
            if pitchMove == move { pitchMove = nil; pitchUndoBook = nil }
        }
    }

    /// The last move to or from Pitches, while its Undo shows.
    struct PitchMove: Equatable {
        let id = UUID()
        let toPitches: Bool
    }
    private(set) var pitchMove: PitchMove?
    @ObservationIgnored private var pitchUndoBook: PitchBook?

    /// Puts it back where it was (and forgets what was learned about the sender).
    func undoPitchMove() {
        guard let before = pitchUndoBook else { return }
        pitchBook = before
        pitchBook.save()
        refreshPitchKeys()
        pitchMove = nil
        pitchUndoBook = nil
    }

    func togglePitch(_ key: String) { setPitch(key, !pitchKeys.contains(key)) }

    /// The sender's address as the classifier saw it (from the open conversation, or demo scripts).
    private func pitchSender(_ thread: MailThread) -> String? {
        let messages = openThread?.key == thread.key ? openThread?.messages ?? [] :
            (DemoData.isDemo(thread.accountEmail) ? demoMessages(thread) : [])
        if let first = messages.first(where: { !$0.isFromMe }) { return first.fromDetail.address.lowercased() }
        return nil
    }

    // MARK: - Demo accounts

    private(set) var showsDemoAccounts = DemoData.isEnabled

    /// Settings › Accounts: the placeholder accounts come and go (their mail is local only).
    func setShowsDemoAccounts(_ on: Bool) {
        if !LaunchMode.current.inMemory { AppDefaults.store.set(on, forKey: "DemoMode") }
        showsDemoAccounts = on
        if on {
            DemoData.seedIfNeeded(context)
            DemoData.addExtrasIfNeeded(context)
            DemoData.markRepliedThreads(context)
            ensureArchiveMailboxes()
        } else {
            if let key = selectedThreadKey, DemoData.accountEmails.contains(where: { key.hasPrefix($0) }) { closeThread() }
            if let email = selection?.accountEmail, DemoData.isDemo(email) { selection = scopeInbox }
            DemoData.remove(context)
        }
        dataVersion += 1
    }

    // MARK: - Sync limit

    /// How many threads to pull per mailbox from real Gmail accounts (while testing with a real inbox).
    /// nil is Everything (Gmail's largest page, 500). Demo mail isn't affected. Persisted.
    static let syncLimitChoices: [Int?] = [10, 25, 100, nil]
    private(set) var syncLimit: Int? = {
        guard let stored = AppDefaults.store.object(forKey: "SyncLimit") as? Int else { return 25 }
        return stored > 0 ? stored : nil
    }()

    var syncMaxResults: Int { syncLimit ?? 500 }

    /// Raising it fetches more on the next refresh; lowering it trims the local cache to the newest N per mailbox
    /// (Gmail itself is untouched).
    func setSyncLimit(_ limit: Int?) {
        let lowered = (limit ?? .max) < (syncLimit ?? .max)
        syncLimit = limit
        if !LaunchMode.current.inMemory { AppDefaults.store.set(limit ?? 0, forKey: "SyncLimit") }
        if lowered, let limit {
            let accounts = ((try? context.fetch(FetchDescriptor<MailAccount>())) ?? []).map(\.email)
            for email in accounts where !DemoData.isDemo(email) { try? sync.trimCache(for: email, limit: limit) }
        } else {
            Task { await refresh() }
        }
    }

    // MARK: - Scheduled send

    private(set) var scheduleBook = ScheduleBook.load()
    @ObservationIgnored private var scheduleClock: Task<Void, Never>?

    /// Sends the open composer at `date` instead of now: it waits in the Scheduled mailbox until then.
    func scheduleComposer(at date: Date) {
        composer?.syncBody()
        guard let composer, composer.canSend else { return }
        draftSaveTask?.cancel()
        let item = ScheduledSend(id: UUID().uuidString, sendAt: date, accountEmail: composer.accountEmail,
                                 threadKey: composer.threadKey, mode: composer.mode, subject: composer.subject,
                                 toText: composer.toText, ccText: composer.ccText, body: composer.body,
                                 quotedText: composer.quotedText, inReplyTo: composer.inReplyTo,
                                 references: composer.references, attachmentPaths: composer.attachments.map(\.path),
                                 targetMessageId: composer.targetMessageId)
        scheduleBook.add(item)
        scheduleBook.save()
        deleteDraft(composer.threadKey)
        self.composer = nil
        upsertScheduledCard(item)
        showListNote("Scheduled for \(SendTime.describe(date))")
    }

    /// Takes a scheduled message back into the composer (it's no longer scheduled until sent or scheduled again).
    func editScheduled(_ id: String) {
        guard let item = scheduleBook.remove(id) else { return }
        scheduleBook.save()
        removeScheduledCard(item)
        let restored = Composer(threadKey: item.threadKey, accountEmail: item.accountEmail, mode: item.mode,
                                subject: item.subject, inReplyTo: item.inReplyTo, references: item.references,
                                quotedText: item.quotedText, to: [], cc: [], body: item.body,
                                attachments: item.attachmentPaths.map { URL(fileURLWithPath: $0) })
        restored.toText = item.toText
        restored.ccText = item.ccText
        restored.targetMessageId = item.targetMessageId
        selectedThreadKey = nil
        openThread = nil
        if item.isNewMessage {
            if composer != nil { collapseComposer() }
            composer = restored
        } else {
            showThread(item.threadKey)
            composer = restored
        }
        saveDraft(restored)
    }

    func cancelScheduled(_ id: String) {
        guard let item = scheduleBook.remove(id) else { return }
        scheduleBook.save()
        removeScheduledCard(item)
        if selectedThreadKey == MailThread.key(item.accountEmail, item.cardThreadId) { closeThread() }
        showListNote("Scheduled message cancelled")
    }

    /// Sends everything that's due. Runs every few seconds, and at launch.
    func sendDueScheduled(now: Date = Date()) async {
        for item in scheduleBook.due(at: now) {
            scheduleBook.remove(item.id)
            scheduleBook.save()
            removeScheduledCard(item)
            if selectedThreadKey == MailThread.key(item.accountEmail, item.cardThreadId) { closeThread() }
            let composer = Composer(threadKey: item.threadKey, accountEmail: item.accountEmail, mode: item.mode,
                                    subject: item.subject, inReplyTo: item.inReplyTo, references: item.references,
                                    quotedText: item.quotedText, to: [], cc: [], body: item.body,
                                    attachments: item.attachmentPaths.map { URL(fileURLWithPath: $0) })
            composer.toText = item.toText
            composer.ccText = item.ccText
            let sent = ThreadMessage(id: "local-\(UUID().uuidString)", from: "me",
                                     to: composer.toContacts.map(\.displayName).joined(separator: ", "), date: now,
                                     bodyText: [item.body.readingText, item.quotedText ?? ""]
                                        .filter { !$0.isEmpty }.joined(separator: "\n\n"))
            if !item.isNewMessage, openThread?.key == item.threadKey { openThread?.messages.append(sent) }
            await deliver(composer, optimistic: sent)
        }
    }

    private func startScheduleClock() {
        scheduleClock?.cancel()
        scheduleClock = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sendDueScheduled()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    func scheduledItem(forKey key: String) -> ScheduledSend? {
        guard let id = key.split(separator: "|").last.map(String.init), id.hasPrefix(ScheduleBook.cardPrefix) else { return nil }
        return scheduleBook.item(String(id.dropFirst(ScheduleBook.cardPrefix.count)))
    }

    /// How a scheduled message reads in the pane.
    private func scheduledPreview(_ item: ScheduledSend) -> ThreadMessage {
        ThreadMessage(id: item.cardThreadId, from: "me",
                      to: EmailContact.list(item.toText).map(\.displayName).joined(separator: ", "), date: item.sendAt,
                      bodyText: [item.body.readingText, item.quotedText ?? ""].filter { !$0.isEmpty }
                        .joined(separator: "\n\n"))
    }

    private func upsertScheduledCard(_ item: ScheduledSend) {
        let key = MailThread.key(item.accountEmail, item.cardThreadId)
        let thread = cachedThread(key) ?? {
            let thread = MailThread(accountEmail: item.accountEmail, threadId: item.cardThreadId)
            context.insert(thread)
            return thread
        }()
        thread.setLabels([ScheduleBook.label])
        thread.lastFromMe = true
        thread.participants = "To " + EmailContact.list(item.toText).map(\.displayName).joined(separator: ", ")
        thread.subject = item.subject.isEmpty ? "(no subject)" : item.subject
        thread.snippet = SendTime.describe(item.sendAt) + " \u{00B7} " + String(item.body.readingText.prefix(120))
        thread.lastDate = item.sendAt
        thread.messageCount = 1
        try? context.save()
    }

    private func removeScheduledCard(_ item: ScheduledSend) {
        if let thread = cachedThread(MailThread.key(item.accountEmail, item.cardThreadId)) {
            context.delete(thread)
            try? context.save()
        }
    }

    /// Cards match the book (it's the source of truth; a card can outlive a crash or a wiped cache).
    private func reconcileScheduledCards() {
        let label = ScheduleBook.label
        let cards = ((try? context.fetch(FetchDescriptor<MailThread>())) ?? []).filter { $0.labelIds.contains(label) }
        let wanted = Set(scheduleBook.items.map { MailThread.key($0.accountEmail, $0.cardThreadId) })
        for card in cards where !wanted.contains(card.key) { context.delete(card) }
        if context.hasChanges { try? context.save() }
        scheduleBook.items.forEach(upsertScheduledCard)
    }

    // MARK: - Signature

    /// A fresh composer's body: the account's signature below an empty line, when it's switched on.
    private func signatureBody(for email: String) -> RichText {
        guard let account = try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first,
              account.includesSignature else { return RichText() }
        return RichText.withSignature(account.signature)
    }

    /// Settings › Accounts: include the Gmail signature (fetched now, and again at each launch).
    func setIncludesSignature(_ on: Bool, for email: String) {
        guard let account = try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first
        else { return }
        account.includesSignature = on
        try? context.save()
        if on { Task { await refreshSignature(for: email) } }
    }

    /// Gmail's signature for the account's primary address (HTML, kept as plain text). Demo accounts get a made-up one.
    func refreshSignature(for email: String) async {
        guard let account = try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first
        else { return }
        if DemoData.isDemo(email) {
            let name = account.displayName.isEmpty ? "Jamie Reed" : account.displayName
            account.signature = "\(name)\nWritten slowly, read twice."
        } else {
            guard let identities = try? await GmailClient(email: email).sendAs(),
                  let primary = identities.first(where: { $0.isPrimary == true }) ?? identities.first else { return }
            account.signature = (primary.signature ?? "").strippingHTML
        }
        try? context.save()
    }

    // MARK: - Sender names

    /// "Work email" (the account's name here), or its address when it has none.
    func accountTitle(_ email: String) -> String {
        _ = dataVersion
        let nickname = (try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first?.nickname) ?? ""
        return nickname.isEmpty ? email : nickname
    }

    func setNickname(_ name: String, for email: String) {
        guard let account = try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first
        else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if account.nickname != trimmed { account.nickname = trimmed; try? context.save() }
    }

    func setDisplayName(_ name: String, for email: String) {
        guard let account = try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first
        else { return }
        account.displayName = name.trimmingCharacters(in: .whitespaces)
        account.nameIsLocal = true
        try? context.save()
    }

    /// The From contact for an account: its name (if set) and address.
    func senderContact(for email: String) -> EmailContact {
        let name = (try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first?.displayName) ?? ""
        return EmailContact(name: name, address: email)
    }

    /// Prefills a real account's name from Gmail's primary send-as identity, unless it was edited here.
    private func syncSenderName(for email: String) async {
        guard let account = try? context.fetch(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == email })).first,
              !account.nameIsLocal,
              let identities = try? await GmailClient(email: email).sendAs(),
              let primary = identities.first(where: { $0.isPrimary == true }) ?? identities.first,
              let name = primary.displayName, !name.isEmpty, name != account.displayName
        else { return }
        account.displayName = name
        try? context.save()
    }

    /// Attachments are copied into the app's own folder: the sandbox only grants access to a picked or dropped file
    /// for this launch, and drafts must still be able to send it after a relaunch.
    func addAttachments(_ urls: [URL]) {
        guard let composer else { return }
        let copies = urls.compactMap { url -> URL? in
            do { return try Self.keepAttachment(url) } catch {
                lastError = "Couldn't attach \(url.lastPathComponent): \(error.localizedDescription)"
                return nil
            }
        }
        composer.attachments += copies.filter { url in !composer.attachments.contains(url) }
        composerDidChange()
    }

    static func keepAttachment(_ url: URL, named name: String? = nil) throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Outgoing/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent((name ?? url.lastPathComponent).replacingOccurrences(of: "/", with: "-"))
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    func removeAttachment(_ url: URL) {
        composer?.attachments.removeAll { $0 == url }
        composerDidChange()
    }

    /// Sends after the undo window: the message shows in the thread right away; Undo brings the composer back.
    func sendComposer() {
        composer?.syncBody()
        guard let composer, composer.canSend else { return }
        draftSaveTask?.cancel()
        // A send already waiting out its undo window goes now, rather than being replaced.
        flushPendingSend()
        let localId = "local-\(UUID().uuidString)"
        let sent = ThreadMessage(id: localId, from: "me",
                                 to: composer.toContacts.map(\.displayName).joined(separator: ", "),
                                 date: Date(),
                                 bodyText: [composer.body.readingText, composer.quotedText ?? ""]
                                    .filter { !$0.isEmpty }.joined(separator: "\n\n"))
        if !composer.isNewMessage, openThread?.key == composer.threadKey { openThread?.messages.append(sent) }
        if let draftId = composer.gmailDraftMessageId { openThread?.messages.removeAll { $0.id == draftId } }
        deleteDraft(composer.threadKey)
        undoSnapshot = composer
        pendingOptimistic = sent
        self.composer = nil
        pendingSend = PendingSend(threadKey: composer.threadKey, messageId: localId)

        pendingSendTask = Task {
            try? await Task.sleep(for: Self.undoWindow)
            guard !Task.isCancelled else { return }
            startDelivery()
        }
    }

    @ObservationIgnored private var pendingOptimistic: ThreadMessage?

    /// Ends the undo window and sends. From here on Undo is gone (the message is on its way).
    private func startDelivery() {
        guard let composer = undoSnapshot, let optimistic = pendingOptimistic, pendingSend?.messageId == optimistic.id
        else { return }
        pendingSend = nil
        undoSnapshot = nil
        pendingOptimistic = nil
        Task { await deliver(composer, optimistic: optimistic) }
    }

    /// Sends a waiting message immediately (another send is starting).
    private func flushPendingSend() {
        guard pendingSend != nil else { return }
        pendingSendTask?.cancel()
        startDelivery()
    }

    /// The toast's ×: no more waiting, send it now.
    func sendNowFromToast() { Task { await sendPendingNow() } }

    /// Sends a message still in its undo window right away (the toast's ×, or quitting) and waits for it.
    func sendPendingNow() async {
        guard pendingSend != nil, let composer = undoSnapshot, let optimistic = pendingOptimistic else { return }
        pendingSendTask?.cancel()
        pendingSend = nil
        undoSnapshot = nil
        pendingOptimistic = nil
        await deliver(composer, optimistic: optimistic)
    }

    var hasPendingSend: Bool { pendingSend != nil }

    func undoSend() {
        guard let pending = pendingSend, let snapshot = undoSnapshot else { return }
        pendingSendTask?.cancel()
        pendingSend = nil
        undoSnapshot = nil
        pendingOptimistic = nil
        if snapshot.isNewMessage {
            if composer != nil { collapseComposer() }
            composer = snapshot
            saveDraft(snapshot)
        } else if openThread?.key == pending.threadKey {
            openThread?.messages.removeAll { $0.id == pending.messageId }
            composer = snapshot
            saveDraft(snapshot)
        } else {
            saveDraft(snapshot)
        }
    }

    private func deliver(_ composer: Composer, optimistic: ThreadMessage) async {
        if composer.isNewMessage { return await deliverNew(composer, optimistic: optimistic) }
        guard let thread = cachedThread(composer.threadKey) else { return }

        if DemoData.isDemo(thread.accountEmail) {
            if let draftId = composer.gmailDraftMessageId { removeDemoDraft(draftId, thread: thread) }
            if demoOutbox.anchors[thread.key] == nil { demoOutbox.anchors[thread.key] = thread.lastDate }
            demoOutbox.sent.append(.init(threadKey: thread.key, id: optimistic.id, to: optimistic.to,
                                         date: optimistic.date, body: optimistic.bodyText))
            demoOutbox.save()
            thread.lastFromMe = true
            thread.snippet = String(optimistic.bodyText.prefix(140))
            thread.lastDate = optimistic.date
            thread.messageCount += 1
            try? context.save()
            return
        }

        do {
            let message = try buildMessage(composer)
            let client = GmailClient(email: thread.accountEmail)
            try await client.send(raw: message.raw, threadId: thread.threadId)
            // Sent from an edited Gmail draft: that draft is done with.
            if let draftId = composer.gmailDraftMessageId, let id = try? await client.draftId(forMessage: draftId) {
                try? await client.deleteDraft(id: id)
            }
            let messages = await loadThread(thread.key)
            if openThread?.key == thread.key, !messages.isEmpty { openThread?.messages = messages }
            await refresh()
        } catch {
            report("Couldn\u{2019}t send, so it\u{2019}s saved as a draft", error)
            if openThread?.key == thread.key { openThread?.messages.removeAll { $0.id == optimistic.id } }
            // Bring the reply back unless something else is being written; either way it's kept as a draft.
            if self.composer == nil, openThread?.key == thread.key { self.composer = composer }
            saveDraft(composer)
        }
    }

    /// A new message: demo accounts get a new thread in Sent; real accounts send without a thread id.
    private func deliverNew(_ composer: Composer, optimistic: ThreadMessage) async {
        if DemoData.isDemo(composer.accountEmail) {
            let thread = MailThread(accountEmail: composer.accountEmail, threadId: "demo-sent-\(UUID().uuidString.prefix(8))")
            thread.setLabels(["SENT"])
            thread.lastFromMe = true
            thread.participants = "me"
            thread.subject = composer.subject.isEmpty ? "(no subject)" : composer.subject
            thread.snippet = String(optimistic.bodyText.prefix(140))
            thread.lastDate = optimistic.date
            thread.messageCount = 1
            context.insert(thread)
            demoOutbox.sent.append(.init(threadKey: thread.key, id: optimistic.id, to: optimistic.to,
                                         date: optimistic.date, body: optimistic.bodyText))
            demoOutbox.save()
            try? context.save()
            return
        }
        do {
            let message = try buildMessage(composer)
            try await GmailClient(email: composer.accountEmail).send(raw: message.raw, threadId: nil)
            await refresh()
        } catch {
            report("Couldn\u{2019}t send, so it\u{2019}s saved as a draft", error)
            if self.composer == nil { self.composer = composer }
            saveDraft(composer)
        }
    }

    // MARK: Drafts saved in Gmail

    /// Demo accounts: drafts edited (new text) or gone (sent or discarded), kept for this run.
    @ObservationIgnored private var demoDraftEdits: [String: String] = [:]
    @ObservationIgnored private var demoDraftsGone: Set<String> = []

    /// Opens a Gmail draft (written here, in Gmail, or another app) in the reply editor: its recipients, subject and
    /// words. Closing the editor saves back to the same draft; sending sends it.
    func editDraft(_ messageId: String) {
        guard let open = openThread, let thread = cachedThread(open.key),
              let draft = open.messages.first(where: { $0.id == messageId && $0.isDraft }) else { return }
        if composer != nil { collapseComposer() }
        let answered = open.messages.last { !$0.isDraft && $0.messageIdHeader != nil }
        let words = draft.paragraphs.joined(separator: "\n\n")
        let made = Composer(threadKey: open.key, accountEmail: thread.accountEmail, mode: .reply,
                            subject: draft.subject ?? thread.subject,
                            inReplyTo: answered?.messageIdHeader, references: draft.references ?? answered?.references,
                            quotedText: nil, to: draft.toContacts.isEmpty ? draft.toDetails : draft.toContacts,
                            cc: draft.ccContacts, body: RichText(runs: [.init(text: words)]))
        made.showsFields = true
        made.gmailDraftMessageId = messageId
        made.targetMessageId = answered?.id
        composer = made
    }

    /// Writes an edited draft back to Gmail (users.drafts.update). If that fails it's kept here as a local draft.
    private func updateGmailDraft(_ composer: Composer, messageId: String) {
        guard let thread = cachedThread(composer.threadKey) else { return }
        if DemoData.isDemo(thread.accountEmail) {
            demoDraftEdits[messageId] = composer.body.plainText
            if openThread?.key == thread.key { openThread?.messages = demoMessages(thread) }
            return
        }
        let email = thread.accountEmail, threadId = thread.threadId, key = thread.key
        Task {
            do {
                let client = GmailClient(email: email)
                guard let id = try await client.draftId(forMessage: messageId) else { throw GmailError.http(404, "Draft not found") }
                try await client.updateDraft(id: id, raw: try buildMessage(composer).raw, threadId: threadId)
                let messages = await loadThread(key)
                if openThread?.key == key, !messages.isEmpty { openThread?.messages = messages }
            } catch {
                report("Couldn\u{2019}t save the draft to Gmail, so it\u{2019}s kept here", error, retry: false)
                saveDraft(composer)
            }
        }
    }

    /// Deletes a Gmail draft for good (users.drafts.delete), after the draft's own "Discard?" was confirmed.
    func discardGmailDraft(_ messageId: String) {
        guard let open = openThread, let thread = cachedThread(open.key) else { return }
        if composer?.gmailDraftMessageId == messageId { discardComposer() }
        openThread?.messages.removeAll { $0.id == messageId }
        if DemoData.isDemo(thread.accountEmail) {
            removeDemoDraft(messageId, thread: thread)
            showListNote("Draft discarded")
            return
        }
        let email = thread.accountEmail, key = thread.key
        Task {
            do {
                let client = GmailClient(email: email)
                guard let id = try await client.draftId(forMessage: messageId) else { throw GmailError.http(404, "Draft not found") }
                try await client.deleteDraft(id: id)
                showListNote("Draft discarded")
                await refresh()
            } catch {
                report("Couldn\u{2019}t discard that draft", error, retry: false)
                let messages = await loadThread(key)
                if openThread?.key == key, !messages.isEmpty { openThread?.messages = messages }
            }
        }
    }

    private func removeDemoDraft(_ messageId: String, thread: MailThread) {
        demoDraftsGone.insert(messageId)
        if !demoMessages(thread).contains(where: \.isDraft) {
            thread.setLabels(thread.labelIds.filter { $0 != "DRAFT" })
            try? context.save()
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
        let pictures = try composer.body.inlineImages.map { path in
            MIMEMessage.InlineImage(contentId: RichText.contentId(path), filename: (path as NSString).lastPathComponent,
                                    data: try Data(contentsOf: URL(fileURLWithPath: path)))
        }
        return MIMEMessage(from: MIMEMessage.addressList([senderContact(for: composer.accountEmail)]),
                           to: composer.toContacts, cc: composer.ccContacts,
                           subject: composer.subject, inReplyTo: composer.inReplyTo, references: composer.references,
                           plainText: plain, html: html, attachments: attachments, inlineImages: pictures)
    }

    private func makeComposer(_ mode: Composer.Mode, thread: MailThread, open: OpenThread,
                              targetId: String? = nil) -> Composer {
        let me = thread.accountEmail
        let messages = open.messages
        let chosen = targetId.flatMap { id in messages.first { $0.id == id } }
        // Thread onto the newest message that has a Message-ID (not a just-sent local copy), or the chosen one.
        let last = chosen ?? messages.last(where: { $0.messageIdHeader != nil }) ?? messages.last
        let target = chosen ?? messages.last(where: { !$0.isFromMe }) ?? last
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
            case .forward, .new:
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
        let composer = Composer(threadKey: open.key, accountEmail: me, mode: mode,
                                subject: MIMEMessage.subject(originalSubject, prefix: mode == .forward ? "Fwd: " : "Re: "),
                                inReplyTo: mode == .forward ? nil : last?.messageIdHeader,
                                references: mode == .forward || references.isEmpty ? nil : references,
                                quotedText: quoted, to: to, cc: cc, body: signatureBody(for: me))
        composer.targetMessageId = chosen?.id
        return composer
    }

    // MARK: Drafts

    private func draft(for key: String) -> ReplyDraft? {
        try? context.fetch(FetchDescriptor<ReplyDraft>(predicate: #Predicate { $0.threadKey == key })).first
    }

    private func saveDraft(_ composer: Composer) {
        let body = (try? JSONEncoder().encode(composer.body)) ?? Data()
        let paths = composer.attachments.map(\.path)
        defer { if composer.isNewMessage { updateNewMessageDraftThread(composer) } }
        if let existing = draft(for: composer.threadKey) {
            existing.subject = composer.subject
            existing.accountEmail = composer.accountEmail
            existing.mode = composer.mode.rawValue
            existing.toText = composer.toText
            existing.ccText = composer.ccText
            existing.bodyData = body
            existing.attachmentPaths = paths
            existing.targetMessageId = composer.targetMessageId
            existing.updatedAt = Date()
        } else {
            let draft = ReplyDraft(threadKey: composer.threadKey, mode: composer.mode.rawValue, toText: composer.toText,
                                   ccText: composer.ccText, bodyData: body, attachmentPaths: paths)
            draft.subject = composer.subject
            draft.accountEmail = composer.accountEmail
            draft.targetMessageId = composer.targetMessageId
            context.insert(draft)
        }
        cachedThread(composer.threadKey)?.hasDraft = true
        try? context.save()
    }

    private func deleteDraft(_ key: String) {
        if let existing = draft(for: key) { context.delete(existing) }
        if key == Composer.newMessageKey { removeNewMessageDraftThreads() }
        cachedThread(key)?.hasDraft = false
        try? context.save()
    }

    /// The new-message draft shows in the Drafts mailbox as a card (local only); opening it reopens the composer.
    static let newDraftThreadId = "local-new-draft"

    private func updateNewMessageDraftThread(_ composer: Composer) {
        removeNewMessageDraftThreads(except: composer.accountEmail)
        let key = MailThread.key(composer.accountEmail, Self.newDraftThreadId)
        let thread = cachedThread(key) ?? {
            let thread = MailThread(accountEmail: composer.accountEmail, threadId: Self.newDraftThreadId)
            context.insert(thread)
            return thread
        }()
        thread.setLabels(["DRAFT"])
        thread.hasDraft = true
        thread.participants = composer.toContacts.map(\.displayName).joined(separator: ", ")
        thread.subject = composer.subject.isEmpty ? "(no subject)" : composer.subject
        thread.snippet = String(composer.body.readingText.prefix(140))
        thread.lastDate = Date()
        thread.messageCount = 1
        try? context.save()
    }

    private func removeNewMessageDraftThreads(except account: String? = nil) {
        let id = Self.newDraftThreadId
        let threads = (try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.threadId == id }))) ?? []
        for thread in threads where thread.accountEmail != account { context.delete(thread) }
        try? context.save()
    }

    private func restoreDraft(for thread: MailThread, open: OpenThread) -> Composer? {
        guard let saved = draft(for: thread.key), let mode = Composer.Mode(rawValue: saved.mode) else { return nil }
        let base = makeComposer(mode, thread: thread, open: open, targetId: saved.targetMessageId)
        base.toText = saved.toText
        base.ccText = saved.ccText
        base.replaceBody((try? JSONDecoder().decode(RichText.self, from: saved.bodyData)) ?? RichText())
        base.attachments = saved.attachmentPaths.map { URL(fileURLWithPath: $0) }
        return base
    }

    /// Keeps a demo card in step with its messages (count, preview, "you replied"), e.g. after an older build
    /// lost a sent reply on relaunch.
    private func reconcileDemoThread(_ thread: MailThread, with messages: [ThreadMessage]) {
        guard let last = messages.last else { return }
        if thread.messageCount != messages.count {
            thread.messageCount = messages.count
            let snippet = String(last.paragraphs.joined(separator: " ").prefix(140))
            if !snippet.isEmpty { thread.snippet = snippet }
        }
        let lastSent = messages.last { !$0.isDraft } ?? last
        if thread.lastFromMe != lastSent.isFromMe { thread.lastFromMe = lastSent.isFromMe }
        if context.hasChanges { try? context.save() }
    }

    private func demoMessages(_ thread: MailThread) -> [ThreadMessage] {
        (DemoData.messages(threadId: thread.threadId, lastDate: demoOutbox.anchors[thread.key] ?? thread.lastDate)
            + demoOutbox.messages(for: thread.key))
            .filter { !demoDraftsGone.contains($0.id) }
            .map { message in
                var message = message
                if let edited = demoDraftEdits[message.id] { message.bodyText = edited }
                return message
            }
            .map { message in
                // Demo scripts mark some messages unread forever; once read here, they stay read.
                var message = message
                if readMessages.contains(message.id) { message.isUnread = false }
                return message
            }
    }

    // MARK: - Reader settings

    func increaseTextSize() { reader.increaseSize() }
    func decreaseTextSize() { reader.decreaseSize() }
    func setTextSize(_ size: Double) { reader.setBodySize(size) }
    func setWarmth(_ warmth: Double) { reader.setWarmth(warmth) }
    func setPaperTexture(_ value: Double) { reader.setPaperTexture(value) }
    func toggleDarkMode() { reader.darkMode.toggle() }

    // MARK: - Private

    private func cachedThread(_ key: String) -> MailThread? {
        try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key })).first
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
                  bodyHTML: message.readableHTMLBody,
                  attachments: message.attachments,
                  isUnread: message.labelIds?.contains("UNREAD") ?? false,
                  fromContact: EmailContact.list(message.header("From")).first,
                  replyToContact: EmailContact.list(message.header("Reply-To")).first,
                  toContacts: EmailContact.list(message.header("To")),
                  ccContacts: EmailContact.list(message.header("Cc")),
                  bccContacts: EmailContact.list(message.header("Bcc")),
                  messageIdHeader: message.header("Message-ID") ?? message.header("Message-Id"),
                  references: message.header("References"),
                  subject: message.header("Subject"),
                  unsubscribe: ListUnsubscribe.parse(header: message.header("List-Unsubscribe"),
                                                     post: message.header("List-Unsubscribe-Post")),
                  isDraft: message.labelIds?.contains("DRAFT") ?? false)
    }
}

#if DEBUG
/// `-ThreadProbe YES`: opens the cached thread with the most messages and logs timings only (never content), then
/// opens it again. Reading only: it doesn't mark anything read.
extension AppModel {
    static let probeLog = Logger(subsystem: "com.papertiger.loveletter", category: "Perf")

    func runThreadProbeIfRequested() {
        guard UserDefaults.standard.bool(forKey: "ThreadProbe") else { return }
        Task {
            try? await Task.sleep(for: .seconds(4))
            let threads = (try? context.fetch(FetchDescriptor<MailThread>())) ?? []
            guard let thread = threads.filter({ !DemoData.isDemo($0.accountEmail) }).max(by: { $0.messageCount < $1.messageCount }) else {
                Self.probeLog.notice("thread probe: no thread"); return
            }
            for round in 1...3 { await probeOpen(thread, round: round) }
            Self.probeLog.notice("thread probe done")
        }
    }

    private func probeOpen(_ thread: MailThread, round: Int) async {
        let log = Self.probeLog
        selectedThreadKey = nil
        openThread = nil
        conversation = nil
        try? await Task.sleep(for: .milliseconds(500))
        // 1: never opened (network); 2: after a relaunch (this Mac's cache); 3: opened a moment ago (memory).
        if round <= 2 { recentThreads[thread.key] = nil; recentOrder.removeAll { $0 == thread.key }; HTMLSanitizer.clearCaches() }
        if round == 1 { try? FileManager.default.removeItem(at: ThreadBodyCache.directory) }
        Self.loadStages = []
        let madeBefore = HTMLWebView.made
        let memBefore = Self.probeMemoryMB()
        let start = CACurrentMediaTime()
        selectedThreadKey = thread.key
        var messages: [ThreadMessage] = []
        var path = "network"
        if let stored = await storedThread(thread.key) { messages = stored.messages; path = round == 3 ? "memory" : "disk" }
        else { messages = await loadThread(thread.key) }
        let loaded = CACurrentMediaTime()
        openThread = OpenThread(key: thread.key, subject: thread.subject, messages: messages, isLoading: false)
        await withCheckedContinuation { c in DispatchQueue.main.async { CATransaction.flush(); DispatchQueue.main.async { c.resume() } } }
        let painted = CACurrentMediaTime()
        try? await Task.sleep(for: .seconds(2))
        let htmlBytes = messages.compactMap(\.bodyHTML).reduce(0) { $0 + $1.utf8.count }
        log.notice("thread probe round \(round) (\(path, privacy: .public)): \(messages.count) messages (\(messages.filter { $0.bodyHTML != nil }.count) HTML, \(htmlBytes / 1024) KB HTML); load \(Int((loaded - start) * 1000)) ms, first paint \(Int((painted - start) * 1000)) ms; open \(self.conversation?.expanded.count ?? 0); web views \(HTMLWebView.made - madeBefore); memory \(Int(memBefore)) -> \(Int(Self.probeMemoryMB())) MB")
        for (stage, ms) in Self.loadStages { log.notice("thread probe   \(stage, privacy: .public): \(ms) ms") }
        if round == 3 {
            // Opening one older message, then everything: the work before each can show.
            let older = messages.dropLast().last { $0.bodyHTML != nil }?.id
            if let older {
                let t = CACurrentMediaTime()
                await prepareBodies([older])
                log.notice("thread probe   open an older message: \(Int((CACurrentMediaTime() - t) * 1000)) ms to prepare")
                if let html = messages.first(where: { $0.id == older })?.bodyHTML {
                    func ms(_ f: () -> Void) -> Int { let a = CACurrentMediaTime(); f(); return Int((CACurrentMediaTime() - a) * 1000) }
                    var clean = ""
                    let a = ms { clean = HTMLSanitizer.sanitize(html) }
                    let b = ms { _ = HTMLSanitizer.hasRemoteImages(html) }
                    let c = ms { _ = HTMLSanitizer.designScore(html) }
                    let d = ms { _ = HTMLSanitizer.isConversational(html) }
                    let e = ms { _ = MailSplitter.split(clean) }
                    log.notice("thread probe   one message (\(html.utf8.count / 1024) KB): sanitize \(a), images \(b), design \(c), conversational \(d), split \(e) ms")
                }
            }
            let t = CACurrentMediaTime()
            await prepareBodies(messages.map(\.id))
            log.notice("thread probe   expand all: \(Int((CACurrentMediaTime() - t) * 1000)) ms to prepare; memory \(Int(Self.probeMemoryMB())) MB")
        }
    }

    nonisolated(unsafe) static var loadStages: [(String, Int)] = []

    static func probeMemoryMB() -> Double {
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
