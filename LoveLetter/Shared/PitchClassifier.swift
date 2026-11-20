import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Decides whether a first-contact email is a cold pitch (unsolicited outreach selling services, products, staffing
/// or partnerships). Everything runs on this Mac: Apple's on-device model when Apple Intelligence is on, otherwise a
/// small phrase scorer. Nothing is sent anywhere and nothing about the email is logged.
enum PitchClassifier {
    struct Input: Sendable {
        let senderName: String
        let senderAddress: String
        let subject: String
        /// Plain text, trimmed to what the model reads.
        let body: String
        /// The email has a List-Unsubscribe header (a newsletter or marketing he signed up for).
        let isBulk: Bool
        /// He has written to this sender before, or replied in this conversation.
        let isKnownSender: Bool
        /// He filed this sender as pitching.
        var forced = false

        var forcedPitch: Input { var copy = self; copy.forced = true; return copy }
    }

    struct Verdict: Codable, Equatable, Sendable {
        let isPitch: Bool
        let confidence: Double
        /// Which path decided it.
        let source: Source
    }

    enum Source: String, Codable, Sendable { case rules, model, phrases }

    /// How much of the body the model reads.
    static let bodyLimit = 1500

    // MARK: - Deciding

    /// Clear cases that never reach the model: newsletters and people he already writes to.
    static func preFilter(_ input: Input) -> Verdict? {
        if input.forced { return Verdict(isPitch: true, confidence: 1, source: .rules) }
        if input.isBulk || input.isKnownSender { return Verdict(isPitch: false, confidence: 1, source: .rules) }
        if isServiceMail(input) { return Verdict(isPitch: false, confidence: 1, source: .rules) }
        return nil
    }

    /// Service mail that only looks like outreach: invitations and notifications from platforms and automated senders
    /// ("Erin invited you to join their Workspace in Webflow").
    static func isServiceMail(_ input: Input) -> Bool {
        let address = input.senderAddress.lowercased()
        let domain = address.split(separator: "@").last.map(String.init) ?? ""
        // (Not hello@ / info@ / team@: cold outreach often comes from those.)
        if PeopleRanking.isAutomated(address) || ["invite", "invites", "invitations", "invitation", "notify", "accounts"]
            .contains(address.split(separator: "@").first.map(String.init) ?? "") {
            return true
        }
        if platformDomains.contains(where: { domain == $0 || domain.hasSuffix("." + $0) }) { return true }
        let subject = input.subject.lowercased()
        return ["invited you", "has invited you", "invitation to", "join their", "join my", "shared a", "shared with you",
                "verify your", "confirm your", "your account", "sign in to", "security alert", "password"]
            .contains { subject.contains($0) }
    }

    /// Platforms whose own mail (invites, mentions, account notices) isn't cold outreach.
    static let platformDomains = ["webflow.com", "slack.com", "google.com", "figma.com", "notion.so", "github.com",
                                  "linkedin.com", "zoom.us", "calendly.com", "dropbox.com", "atlassian.com", "atlassian.net",
                                  "asana.com", "apple.com", "microsoft.com", "docusign.net", "hubspot.com", "trello.com",
                                  "miro.com", "loom.com", "airtable.com", "monday.com", "clickup.com", "canva.com",
                                  "vercel.com", "stripe.com", "shopify.com", "squarespace.com", "wix.com", "framer.com"]

    static func classify(_ input: Input, useModel: Bool = true) async -> Verdict {
        if let ruled = preFilter(input) { return ruled }
        if useModel, let verdict = await modelVerdict(input) { return verdict }
        return phraseVerdict(input)
    }

    /// Whether Apple's on-device model can run here (macOS 26 or later, Apple Intelligence on).
    static var modelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    // MARK: - Apple's model

    static let instructions = """
    You sort a person's incoming email. Decide whether an email is a cold pitch: unsolicited outreach from a stranger \
    trying to sell services, products, software, development or design help, lead generation, SEO, staffing, or a \
    partnership. Not cold pitches: personal mail, replies, work conversations, receipts, notifications, account or \
    security mail, calendar invites, and newsletters or marketing from companies the person signed up for.
    """

    private static func modelVerdict(_ input: Input) async -> Verdict? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard modelAvailable else { return nil }
            let session = LanguageModelSession(instructions: instructions)
            let prompt = "From: \(input.senderName) <\(input.senderAddress)>\nSubject: \(input.subject)\n\n"
                + String(input.body.prefix(bodyLimit))
            guard let response = try? await session.respond(to: prompt, generating: ModelVerdict.self) else { return nil }
            let verdict = response.content
            return Verdict(isPitch: verdict.isColdPitch, confidence: min(max(verdict.confidence, 0), 1), source: .model)
        }
        #endif
        return nil
    }

    // MARK: - Phrases (when the model isn't available)

    /// Phrases cold outreach leans on, with how strongly each one counts.
    static let phrases: [(String, Double)] = [
        ("quick question", 1), ("hop on a call", 1.5), ("quick call", 1.2), ("15 minutes", 1.2), ("15-minute", 1.2),
        ("15 min", 1), ("i came across", 1.2), ("came across your", 1.2), ("we help agencies", 2), ("we help", 0.8),
        ("white label", 2), ("white-label", 2), ("outsourc", 1.5), ("lead generation", 1.5), ("qualified calls", 1.5),
        ("book a call", 1.2), ("worth a chat", 1.2), ("open to a", 0.8), ("would you be open", 1.2),
        ("happy to share", 0.8), ("send over a proposal", 1.5), ("our team can", 1), ("our agency", 1),
        ("seo", 1), ("rankings", 0.8), ("pre-vetted", 1.5), ("dedicated developers", 1.5), ("overflow", 1),
        ("partnership", 0.8), ("boost your", 1), ("grow your", 0.8), ("at a fraction", 1.2), ("less than local", 1.2),
        ("case study", 0.5), ("free audit", 1.5), ("demo", 0.5), ("following up on my last", 1.2),
        ("just following up", 1.2), ("bump this", 1.2),
    ]

    static let threshold = 2.0

    static func phraseScore(_ input: Input) -> Double {
        let text = (input.subject + " " + input.body).lowercased()
        return phrases.reduce(0) { $0 + (text.contains($1.0) ? $1.1 : 0) }
    }

    static func phraseVerdict(_ input: Input) -> Verdict {
        let score = phraseScore(input)
        return Verdict(isPitch: score >= threshold, confidence: min(score / (threshold * 2), 1), source: .phrases)
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct ModelVerdict {
    @Guide(description: "True only for unsolicited cold outreach selling services, products, hiring help, or partnerships")
    var isColdPitch: Bool
    @Guide(description: "How sure, from 0 to 1")
    var confidence: Double
    @Guide(description: "A few words on why")
    var reason: String
}
#endif

/// What's been decided, kept on this Mac: verdicts per conversation, and senders he has sorted by hand.
struct PitchBook: Codable, Equatable {
    /// Thread key → verdict.
    var verdicts: [String: PitchClassifier.Verdict] = [:]
    /// Senders he said aren't pitching ("Not a pitch"), and senders he filed as pitches. Lowercased addresses.
    var trusted: Set<String> = []
    var pitchers: Set<String> = []

    nonisolated(unsafe) static var fileURL: URL? = LaunchMode.current.inMemory ? nil :
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pitches.json")

    static func load() -> PitchBook {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let book = try? JSONDecoder().decode(PitchBook.self, from: data) else { return PitchBook() }
        return book
    }

    func save() {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
