import Foundation
import SwiftData

/// Dummy accounts, labels and threads so the app can be explored without Google credentials.
enum DemoData {
    static let personal = "me@example.com"
    static let work = "me@work.example"
    static let accountEmails: Set<String> = [personal, work]

    /// Demo accounts show when you turn them on (Settings › Accounts), or by default when real sign-in isn't set
    /// up. Tests, stress runs and screen renders always have them.
    static var isEnabled: Bool {
        if LaunchMode.current.inMemory || UserDefaults.standard.bool(forKey: "RenderScreens") { return true }
        if let chosen = UserDefaults.standard.object(forKey: "DemoMode") as? Bool { return chosen }
        return !OAuthConfig.isConfigured
    }

    /// Removes the demo accounts and everything of theirs (local only).
    @MainActor
    static func remove(_ context: ModelContext) {
        for email in accountEmails {
            try? context.delete(model: MailThread.self, where: #Predicate { $0.accountEmail == email })
            try? context.delete(model: MailLabel.self, where: #Predicate { $0.accountEmail == email })
            try? context.delete(model: MailAccount.self, where: #Predicate { $0.email == email })
        }
        try? context.save()
    }

    static func isDemo(_ email: String) -> Bool { accountEmails.contains(email) }

    /// The demo's people, for recipient suggestions (made-up names and addresses).
    static let people: [Person] = {
        let now = Date()
        func person(_ name: String, sent: Int, received: Int, days: Double) -> Person {
            let contact = EmailContact.named(name)
            let date = now.addingTimeInterval(-days * 86_400)
            return Person(email: contact.address, name: name, sent: sent, received: received,
                          lastSent: sent > 0 ? date : nil, lastReceived: received > 0 ? date : nil)
        }
        return [person("Mara Ellison", sent: 6, received: 7, days: 1), person("Rowan Hale", sent: 3, received: 6, days: 2),
                person("Theo Park", sent: 2, received: 4, days: 5), person("Sam Okafor", sent: 2, received: 4, days: 3),
                person("Ana Ruiz", sent: 4, received: 4, days: 4), person("Lena Fischer", sent: 0, received: 2, days: 12),
                person("Lena Brooks", sent: 1, received: 1, days: 30)]
    }()

    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        let personal = personal
        let existing = (try? context.fetchCount(FetchDescriptor<MailAccount>(predicate: #Predicate { $0.email == personal }))) ?? 0
        guard existing == 0 else { return }

        let now = Date()

        let personalAccount = MailAccount(email: personal)
        personalAccount.addedAt = now
        let workAccount = MailAccount(email: work)
        workAccount.addedAt = now.addingTimeInterval(1)
        context.insert(personalAccount)
        context.insert(workAccount)

        for (email, inboxUnread) in [(personal, 3), (work, 2)] {
            let system: [(String, String, Int)] = [
                ("INBOX", "Inbox", inboxUnread),
                ("STARRED", "Starred", 0),
                ("SENT", "Sent", 0),
                ("DRAFT", "Drafts", 0),
                ("TRASH", "Trash", 0),
            ]
            for (id, name, unread) in system {
                context.insert(MailLabel(accountEmail: email, labelId: id, name: name, isSystem: true, unreadCount: unread))
            }
        }

        let userLabels: [(String, String, String)] = [
            (personal, "Label_1", "Family"),
            (personal, "Label_2", "Receipts"),
            (personal, "Label_3", "Travel"),
            (work, "Label_10", "Clients"),
            (work, "Label_11", "Invoices"),
        ]
        for (email, id, name) in userLabels {
            context.insert(MailLabel(accountEmail: email, labelId: id, name: name, isSystem: false, unreadCount: 0))
        }

        struct Seed {
            let account: String
            let participants: String
            let subject: String
            let snippet: String
            let minutesAgo: Double
            let labels: [String]
            let messages: Int
        }

        let hour = 60.0
        let day = 24 * hour
        let seeds: [Seed] = [
            Seed(account: personal, participants: "Mara Ellison", subject: "Sunday dinner?",
                 snippet: "We're thinking of doing something simple this week. Soup, bread, and a long walk after if the weather holds.",
                 minutesAgo: 12, labels: ["INBOX", "UNREAD", "Label_1"], messages: 3),
            Seed(account: work, participants: "Theo Park", subject: "Homepage copy, second pass",
                 snippet: "I tightened the opening and cut the third section entirely. Let me know if it reads too quiet now.",
                 minutesAgo: 48, labels: ["INBOX", "UNREAD", "Label_10"], messages: 2),
            Seed(account: personal, participants: "Juniper Books", subject: "Your order has shipped",
                 snippet: "The Elements of Typographic Style is on its way and should arrive by Thursday.",
                 minutesAgo: 95, labels: ["INBOX", "UNREAD", "Label_2"], messages: 1),
            Seed(account: work, participants: "Ana Ruiz, me", subject: "Q1 planning notes",
                 snippet: "Attached the notes from this morning. The short version: fewer projects, more time on each.",
                 minutesAgo: 3 * hour, labels: ["INBOX", "UNREAD", "STARRED"], messages: 4),
            Seed(account: personal, participants: "Sam Okafor", subject: "Lisbon in March",
                 snippet: "Found a small flat near Alfama with a terrace. Are the second and third weeks still open for you?",
                 minutesAgo: 26 * hour, labels: ["INBOX", "UNREAD", "STARRED", "Label_3"], messages: 5),
            Seed(account: work, participants: "Studio Billing", subject: "Invoice 2026-114",
                 snippet: "Your invoice for February is ready. Payment is due within thirty days.",
                 minutesAgo: 30 * hour, labels: ["INBOX", "Label_11"], messages: 1),
            Seed(account: personal, participants: "Rowan Hale", subject: "Re: that article",
                 snippet: "I finally read it. You were right about the part on margins; I keep noticing them everywhere now.",
                 minutesAgo: 2 * day, labels: ["INBOX"], messages: 2),
            Seed(account: work, participants: "Lena Fischer", subject: "Type specimens",
                 snippet: "Sending over the specimens for the serif we discussed. The italic is lovely at text sizes.",
                 minutesAgo: 4 * day, labels: ["INBOX", "STARRED", "Label_10"], messages: 3),
            Seed(account: personal, participants: "Neighborhood Garden", subject: "Spring planting day",
                 snippet: "Join us on the first Saturday of April. Bring gloves; we'll have seedlings and coffee.",
                 minutesAgo: 9 * day, labels: ["INBOX"], messages: 1),
            Seed(account: personal, participants: "me", subject: "Notes to self",
                 snippet: "Books to find, a recipe to try, and the name of that song from the café.",
                 minutesAgo: 12 * day, labels: ["SENT"], messages: 1),
            Seed(account: work, participants: "me", subject: "Re: Homepage copy",
                 snippet: "Thanks, Theo. This is close. One more pass on the closing line and I think we're there.",
                 minutesAgo: 2 * day, labels: ["SENT"], messages: 2),
            Seed(account: personal, participants: "Harbor Airlines", subject: "Trip confirmation",
                 snippet: "Your booking is confirmed. Check-in opens twenty-four hours before departure.",
                 minutesAgo: 40 * day, labels: ["Label_3"], messages: 1),
        ]

        for (index, seed) in seeds.enumerated() {
            let thread = MailThread(accountEmail: seed.account, threadId: "demo-\(index + 1)")
            thread.setLabels(seed.labels)
            thread.participants = seed.participants
            thread.subject = seed.subject
            thread.snippet = seed.snippet
            thread.lastDate = now.addingTimeInterval(-seed.minutesAgo * 60)
            thread.messageCount = seed.messages
            context.insert(thread)
        }

        try? context.save()
    }

    /// Profiling: `threads` demo threads across both accounts with varied lengths, some HTML-like subjects,
    /// some with drafts/stars/unread, spread over the last two years. Seeds the normal demo first.
    @MainActor
    static func seedStress(_ context: ModelContext, threads count: Int) {
        seedIfNeeded(context)
        addExtrasIfNeeded(context)
        let names = ["Mara Ellison", "Theo Park", "Ana Ruiz", "Sam Okafor", "Lena Fischer", "Rowan Hale", "Juniper Books",
                     "Studio Billing", "Harbor Airlines", "Neighborhood Garden", "The Slow Reader", "Iris Nakamura",
                     "Benedikt Øster", "Zoë Laurent", "\u{0645}\u{0631}\u{064A}\u{0645}", "Kai \u{1F33F}"]
        let subjects = ["Sunday dinner?", "Homepage copy, second pass", "Invoice", "Lisbon in March", "Type specimens",
                        "Re: that article", "Q1 planning notes", "Your order has shipped", "Spring planting day",
                        "A very long subject line that keeps going well past the width of the card so it has to truncate somewhere",
                        "\u{1F389} Launch notes", "Fwd: receipts"]
        let snippets = ["Soup, bread, and a long walk after if the weather holds.",
                        "I tightened the opening and cut the third section entirely.",
                        "Payment is due within thirty days.",
                        "Found a small flat near Alfama with a terrace.",
                        "The italic is lovely at text sizes."]
        let labelSets: [[String]] = [["INBOX"], ["INBOX", "UNREAD"], ["INBOX", "STARRED"], ["SENT"], ["Label_1"], ["INBOX", "Label_10"]]
        let now = Date()
        for index in 0..<count {
            let account = index % 2 == 0 ? personal : work
            let thread = MailThread(accountEmail: account, threadId: "stress-\(index)")
            thread.setLabels(labelSets[index % labelSets.count])
            thread.participants = names[index % names.count]
            thread.subject = subjects[(index * 7) % subjects.count] + (index % 3 == 0 ? " \(index)" : "")
            thread.snippet = snippets[(index * 3) % snippets.count]
            thread.lastDate = now.addingTimeInterval(-Double(index) * 3_600 * 3.5)
            thread.messageCount = 1 + index % 6
            context.insert(thread)
            if index % 1000 == 999 { try? context.save() }
        }
        try? context.save()
    }

    /// Marks demo threads whose newest scripted message is mine ("you replied"), including in existing stores.
    @MainActor
    static func markRepliedThreads(_ context: ModelContext) {
        let threads = (try? context.fetch(FetchDescriptor<MailThread>(predicate: #Predicate { $0.threadId.starts(with: "demo-") }))) ?? []
        var changed = false
        for thread in threads {
            // A draft isn't a reply.
            let fromMe = messages(threadId: thread.threadId, lastDate: thread.lastDate).last { !$0.isDraft }?.isFromMe ?? false
            if fromMe != thread.lastFromMe { thread.lastFromMe = fromMe; changed = true }
        }
        if changed { try? context.save() }
    }

    /// Demo threads added after the first seed (HTML mail), inserted into existing demo stores too.
    @MainActor
    static func addExtrasIfNeeded(_ context: ModelContext) {
        let extras: [(id: String, account: String, from: String, subject: String, snippet: String, minutesAgo: Double, labels: [String])] = [
            ("demo-13", personal, "The Slow Reader", "Issue 42: On margins",
             "Why the empty space around a page is doing more work than you think.", 70, ["INBOX", "UNREAD"]),
            ("demo-14", personal, "Juniper Books", "Receipt for order 4821",
             "The Elements of Typographic Style, $32.00. Total $36.40.", 100, ["INBOX", "Label_2"]),
            ("demo-15", personal, "Mara Ellison, Rowan Hale, me", "Book club, next year",
             "Final list is in. Eight books, first Thursdays, the back table.", 30, ["INBOX", "UNREAD", "Label_1"]),
            ("demo-16", personal, "Fernwood Supply Co.", "The winter desk sale",
             "20% off notebooks, pens and lamps through Sunday.", 160, ["INBOX", "UNREAD"]),
            ("demo-17", personal, "Ada Quill", "On keeping a commonplace book",
             "Notes from the Orchard, no. 18. On keeping a commonplace book.", 220, ["INBOX"]),
            ("demo-18", personal, "Sam Okafor, me", "Train tickets",
             "Perfect. I'll bring the good thermos.", 60 * 30, []),
            ("demo-19", work, "Ana Ruiz", "Offsite agenda",
             "Offsite agenda, final: one morning, three questions, no slides.", 60 * 52, []),
            ("demo-21", personal, "Rowan Hale", "Spring reading list",
             "Here's the reading list for the spring. I kept it short.", 20, ["INBOX"]),
            ("demo-22", personal, "Paperleaf Rewards", "You've earned a reward",
             "You've earned a reward. Member since 2024. Rewards balance: $10.00.", 400, ["INBOX"]),
            ("demo-23", personal, "Lantern Transit", "Your trip receipt",
             "Your trip receipt. Harbor St to Elm Park, $14.20.", 130, ["INBOX"]),
            ("demo-25", personal, "Arjun Mehta", "Webflow dev support for your studio?",
             "I came across Paper Tiger's work and loved the Northwind site.", 25, ["INBOX", "UNREAD"]),
            ("demo-26", work, "Lena Brooks", "Quick question",
             "Quick question: who handles lead generation at your studio?", 50, ["INBOX", "UNREAD"]),
            ("demo-24", personal, "Theo Park, me", "Print shop on Friday",
             "Friday works. Could we meet there at two, so we have time to look through the paper samples", 45,
             ["INBOX", "DRAFT"]),
            ("demo-20", personal, "Weekly Digest", "Your week in numbers",
             "Your week in numbers: 42 emails, 9 replies, 3 starred.", 60 * 75, ["TRASH"]),
        ]
        let now = Date()
        var inserted = false
        for extra in extras {
            let key = MailThread.key(extra.account, extra.id)
            let exists = ((try? context.fetchCount(FetchDescriptor<MailThread>(predicate: #Predicate { $0.key == key }))) ?? 0) > 0
            guard !exists else { continue }
            let thread = MailThread(accountEmail: extra.account, threadId: extra.id)
            thread.setLabels(extra.labels)
            thread.participants = extra.from
            thread.subject = extra.subject
            thread.snippet = extra.snippet
            thread.lastDate = now.addingTimeInterval(-extra.minutesAgo * 60)
            thread.messageCount = max(1, messages(threadId: extra.id, lastDate: thread.lastDate).count)
            context.insert(thread)
            if extra.labels.contains("UNREAD") {
                let labelKey = MailLabel.key(extra.account, "INBOX")
                if let inbox = try? context.fetch(FetchDescriptor<MailLabel>(predicate: #Predicate { $0.key == labelKey })).first {
                    inbox.unreadCount += 1
                }
            }
            inserted = true
        }
        if inserted { try? context.save() }
    }
}
