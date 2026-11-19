import Contacts
import Foundation
import SwiftData

/// Recipient suggestions: people from your mail (always), your Google contacts (if you allow it, per account) and
/// this Mac's Contacts (off unless turned on in Settings › Privacy). Everything stays on this Mac.
extension AppModel {
    // MARK: Building the book

    /// Every address of yours (never suggested to yourself).
    var myAddresses: Set<String> {
        Set(allAccountEmails.map { $0.lowercased() })
    }

    /// At launch: load what's saved, then Contacts if it's on, then any Google contacts that are due.
    func startPeople() {
        let accounts = allAccountEmails
        Task {
            await peopleBook.load(accounts: accounts)
            await refreshPeopleSnapshot()
            if suggestsMacContacts { await loadMacContacts() }
            await refreshGoogleContactsIfDue()
        }
    }

    /// Counts who's on these messages (called as mail syncs and conversations load). Off the main thread.
    func recordPeople(_ messages: [GmailMessage], account: String) {
        guard !messages.isEmpty, !DemoData.isDemo(account) else { return }
        let me = myAddresses
        let book = peopleBook
        Task.detached(priority: .utility) {
            await book.record(messages, account: account, me: me)
            await self.refreshPeopleSnapshot()
        }
    }

    func refreshPeopleSnapshot() async {
        peopleSnapshot = await peopleBook.snapshot()
    }

    func forgetPeople(for account: String) {
        Task { await peopleBook.remove(account: account); await refreshPeopleSnapshot() }
        for key in GoogleContactsKey.allCases { UserDefaults.standard.removeObject(forKey: key.name(account)) }
    }

    // MARK: Suggesting

    /// Up to six people for what's typed in a To/Cc field: the From account's people first. People already on
    /// the message, your own addresses and no-reply senders aren't suggested.
    func recipientSuggestions(_ query: String, fromAccount: String, excluding: [EmailContact]) -> [Person] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        let exclude = myAddresses.union(excluding.map { $0.address.lowercased() })
        var people = peopleSnapshot
        if DemoData.isDemo(fromAccount), people[fromAccount] == nil { people[fromAccount] = DemoData.people }
        return PeopleRanking.suggestions(trimmed, people: people, fromAccount: fromAccount, exclude: exclude)
    }

    // MARK: Google contacts (asked once per account)

    enum GoogleContactsKey: String, CaseIterable {
        case decision, lastSync, connectionsToken, otherContactsToken
        func name(_ account: String) -> String { "GoogleContacts.\(rawValue).\(account.lowercased())" }
    }

    enum GoogleContactsDecision: String { case allowed, declined }

    func googleContactsDecision(_ account: String) -> GoogleContactsDecision? {
        UserDefaults.standard.string(forKey: GoogleContactsKey.decision.name(account)).flatMap(GoogleContactsDecision.init)
    }

    /// The composer asks once per account ("Suggest people from your Google contacts?"), never for demo mail.
    func asksAboutGoogleContacts(_ account: String) -> Bool {
        !LaunchMode.current.inMemory && !DemoData.isDemo(account) && googleContactsDecision(account) == nil
            && OAuthConfig.isConfigured
    }

    func declineGoogleContacts(_ account: String) {
        UserDefaults.standard.set(GoogleContactsDecision.declined.rawValue, forKey: GoogleContactsKey.decision.name(account))
        peopleVersion += 1
    }

    /// Allow: Google's consent for read-only contacts (on top of what's granted, in the browser), then a first fetch.
    func allowGoogleContacts(_ account: String) {
        Task {
            let granted = await grantsGoogleContacts(account) ? true : await requestGoogleContactsScopes(account)
            UserDefaults.standard.set((granted ? GoogleContactsDecision.allowed : .declined).rawValue,
                                      forKey: GoogleContactsKey.decision.name(account))
            peopleVersion += 1
            if granted { await syncGoogleContacts(account) }
        }
    }

    private func grantsGoogleContacts(_ account: String) async -> Bool {
        for scope in GoogleContacts.scopes where !(await TokenProvider.shared.grants(scope, for: account)) { return false }
        return true
    }

    private func requestGoogleContactsScopes(_ account: String) async -> Bool {
        do {
            let result = try await GoogleOAuth.signIn(loginHint: account, extraScopes: GoogleContacts.scopes)
            guard result.email.caseInsensitiveCompare(account) == .orderedSame else { return false }
            try await TokenProvider.shared.store(result.tokens, for: account)
            return GoogleContacts.scopes.allSatisfy(result.tokens.grants)
        } catch {
            return false
        }
    }

    /// Daily, for accounts that allowed it.
    func refreshGoogleContactsIfDue() async {
        for account in allAccountEmails where googleContactsDecision(account) == .allowed && !DemoData.isDemo(account) {
            let last = UserDefaults.standard.object(forKey: GoogleContactsKey.lastSync.name(account)) as? Date ?? .distantPast
            if Date().timeIntervalSince(last) >= GoogleContacts.refreshInterval { await syncGoogleContacts(account) }
        }
    }

    /// Fetches contacts and other contacts (only what changed, once there's a sync token). Quiet on failure.
    func syncGoogleContacts(_ account: String) async {
        guard await grantsGoogleContacts(account) else { return }
        let defaults = UserDefaults.standard
        let me = myAddresses
        for list in GoogleContacts.List.allCases {
            let tokenKey = (list == .connections ? GoogleContactsKey.connectionsToken : .otherContactsToken).name(account)
            guard let (result, full) = try? await GoogleContacts.fetch(list, account: account,
                                                                     syncToken: defaults.string(forKey: tokenKey)) else { return }
            await peopleBook.addContacts(result.added, account: account, me: me, replacing: full && list == .connections)
            if !result.removed.isEmpty { await peopleBook.removeContacts(result.removed, account: account) }
            if let token = result.syncTokens[list.rawValue] { defaults.set(token, forKey: tokenKey) }
        }
        defaults.set(Date(), forKey: GoogleContactsKey.lastSync.name(account))
        await refreshPeopleSnapshot()
    }

    // MARK: This Mac's Contacts (optional)

    static let macContactsAccount = "contacts.local"

    func setSuggestsMacContacts(_ on: Bool) {
        if on {
            Task {
                let store = CNContactStore()
                let granted = (try? await store.requestAccess(for: .contacts)) ?? false
                suggestsMacContacts = granted
                if !LaunchMode.current.inMemory { UserDefaults.standard.set(granted, forKey: "SuggestsMacContacts") }
                if granted { await loadMacContacts() } else { showListNote("LoveLetter can\u{2019}t see Contacts. You can allow it in System Settings › Privacy & Security.") }
            }
        } else {
            suggestsMacContacts = false
            if !LaunchMode.current.inMemory { UserDefaults.standard.set(false, forKey: "SuggestsMacContacts") }
            Task { await peopleBook.remove(account: Self.macContactsAccount); await refreshPeopleSnapshot() }
        }
    }

    func loadMacContacts() async {
        let me = myAddresses
        let contacts = await Task.detached(priority: .utility) { () -> [EmailContact] in
            let store = CNContactStore()
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey, CNContactEmailAddressesKey]
                .map { $0 as CNKeyDescriptor }
            var found: [EmailContact] = []
            try? store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
                let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                for address in contact.emailAddresses {
                    found.append(EmailContact(name: name.isEmpty ? contact.organizationName : name,
                                              address: (address.value as String).lowercased()))
                }
            }
            return found
        }.value
        await peopleBook.addContacts(contacts, account: Self.macContactsAccount, me: me, replacing: true)
        await refreshPeopleSnapshot()
    }
}
