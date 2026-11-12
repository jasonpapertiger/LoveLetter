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

    var isConfigured: Bool { OAuthConfig.isConfigured }

    private let context: ModelContext
    private let sync: SyncEngine
    private var signInTask: Task<Void, Never>?
    private var autoRefreshTask: Task<Void, Never>?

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
        selectedThreadKey = nil
        Task { await refresh() }
    }
}
