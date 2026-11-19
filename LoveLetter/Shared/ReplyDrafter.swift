import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writes a reply draft for the open conversation, streamed as it's written. On this Mac only: Apple's on-device
/// model (the same availability as Pitches). Nothing is sent anywhere and no email text is logged.
protocol ReplyDrafting: Sendable {
    var isAvailable: Bool { get }
    /// Cumulative text, a little more each time.
    func draft(_ request: ReplyDraftRequest) -> AsyncThrowingStream<String, Error>
}

struct ReplyDraftRequest: Sendable, Equatable {
    struct Message: Sendable, Equatable {
        let from: String
        let date: Date
        let text: String
    }
    /// Oldest first; only the latest few, each trimmed.
    let messages: [Message]
    /// The name to sign with.
    let signOff: String

    static let messageLimit = 4
    static let messageChars = 1200

    /// The prompt: the latest messages, newest last.
    var prompt: String {
        let thread = messages.map { message in
            "From: \(message.from)\nDate: \(message.date.formatted(date: .abbreviated, time: .shortened))\n\n"
                + String(message.text.prefix(Self.messageChars))
        }.joined(separator: "\n\n---\n\n")
        return "Here is the conversation, newest last:\n\n\(thread)\n\nWrite \(signOff)'s reply to the newest message."
    }

    var instructions: String {
        """
        You write email replies for \(signOff). Match the conversation's tone and keep it concise: a few short \
        sentences. Answer what the newest message asks. Never invent facts, times, prices, names or commitments; \
        where something isn't known, write a placeholder in square brackets such as [time] or [date]. Reply with \
        the email body only: no subject line and no quoted text. End with a short sign-off and the name \
        \(signOff).
        """
    }
}

struct AppleReplyDrafter: ReplyDrafting {
    var isAvailable: Bool { PitchClassifier.modelAvailable }

    func draft(_ request: ReplyDraftRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                #if canImport(FoundationModels)
                if #available(macOS 26.0, *), PitchClassifier.modelAvailable {
                    do {
                        let session = LanguageModelSession(instructions: request.instructions)
                        for try await snapshot in session.streamResponse(to: request.prompt) {
                            continuation.yield(snapshot.content)
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                    return
                }
                #endif
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
