import Foundation

/// Runs Claude Code on this Mac in headless mode (`claude -p`), signed in with the person's own subscription: no API
/// key, nothing stored. It runs with every tool off and no MCP servers, in an empty temporary folder, so it can only
/// read the prompt and write an answer. Used by the Assistant when its AI is set to Claude.
protocol ClaudeRunning: Sendable {
    /// The structured answer (decoded from `--json-schema` output), or nil when Claude isn't there or fails.
    func run(prompt: String, system: String, schema: String?) async -> ClaudeResult
}

enum ClaudeResult: Sendable, Equatable {
    case ok(String)
    /// Not installed, not signed in, timed out or failed: say so quietly and fall back.
    case unavailable(String)
}

struct ClaudeRunner: ClaudeRunning {
    /// A call that takes longer than this is given up (the page falls back for what's left).
    static let timeout: TimeInterval = 120
    /// A quick model is plenty for short phrases and dates.
    static let model = "haiku"

    /// Where `claude` is. Apps don't get the shell's PATH: look in the usual places, then ask a login shell once.
    /// The person's real home folder (inside the sandbox, the app's "home" is its container).
    static var realHome: String {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }

    static func locate() -> String? {
        let home = realHome
        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude",
                          "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude"]
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return found }
        if let cached = AppDefaults.store.string(forKey: "ClaudePath"), FileManager.default.isExecutableFile(atPath: cached) {
            return cached
        }
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shell.arguments = ["-lc", "command -v claude"]
        let out = Pipe()
        shell.standardOutput = out
        shell.standardError = FileHandle.nullDevice
        guard (try? shell.run()) != nil else { return nil }
        shell.waitUntilExit()
        let path = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else { return nil }
        AppDefaults.store.set(path, forKey: "ClaudePath")
        return path
    }

    /// The arguments: print mode, JSON out, no tools, no MCP servers, nothing saved, a small fast model.
    static func arguments(system: String, schema: String?) -> [String] {
        var arguments = ["-p", "--output-format", "json", "--model", model, "--tools", "",
                         "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
                         "--no-session-persistence", "--system-prompt", system]
        if let schema { arguments += ["--json-schema", schema] }
        return arguments
    }

    /// The answer from Claude's JSON output: the structured output when a schema was given, else the result text.
    static func answer(fromOutput data: Data) -> ClaudeResult {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unavailable("Claude gave no answer")
        }
        if (object["is_error"] as? Bool) == true {
            return .unavailable((object["result"] as? String).map { String($0.prefix(120)) } ?? "Claude couldn\u{2019}t answer")
        }
        if let structured = object["structured_output"],
           let json = try? JSONSerialization.data(withJSONObject: structured), let text = String(data: json, encoding: .utf8) {
            return .ok(text)
        }
        if let result = object["result"] as? String { return .ok(result) }
        return .unavailable("Claude gave no answer")
    }

    /// The running claude, so cancelling the work stops it.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false
        func set(_ process: Process) -> Bool { lock.withLock { self.process = process; return !cancelled } }
        func cancel() { lock.withLock { cancelled = true; process?.terminate() } }
    }

    func run(prompt: String, system: String, schema: String?) async -> ClaudeResult {
        guard let path = Self.locate() else { return .unavailable("Claude Code isn\u{2019}t installed on this Mac") }
        let running = Running()
        return await withTaskCancellationHandler {
            await launch(path: path, prompt: prompt, system: system, schema: schema, running: running)
        } onCancel: {
            running.cancel()
        }
    }

    private func launch(path: String, prompt: String, system: String, schema: String?, running: Running) async -> ClaudeResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                // An empty folder of its own: nothing for it to read or change.
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LoveLetterClaude-\(UUID().uuidString)")
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = Self.arguments(system: system, schema: schema)
                process.currentDirectoryURL = folder
                var environment = ProcessInfo.processInfo.environment
                environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (environment["PATH"] ?? "")
                environment["HOME"] = Self.realHome
                process.environment = environment
                let input = Pipe(), output = Pipe(), errors = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = errors
                do { try process.run() } catch {
                    continuation.resume(returning: .unavailable("Claude couldn\u{2019}t start"))
                    return
                }
                guard running.set(process) else {
                    process.terminate()
                    continuation.resume(returning: .unavailable("cancelled"))
                    return
                }
                input.fileHandleForWriting.write(Data(prompt.utf8))
                try? input.fileHandleForWriting.close()
                // Read as it comes (a full pipe would stall it), and give up after the timeout.
                var data = Data()
                let reader = DispatchQueue(label: "claude.output")
                let done = DispatchSemaphore(value: 0)
                reader.async { data = output.fileHandleForReading.readDataToEndOfFile(); done.signal() }
                if done.wait(timeout: .now() + Self.timeout) == .timedOut {
                    process.terminate()
                    continuation.resume(returning: .unavailable("Claude took too long"))
                    return
                }
                process.waitUntilExit()
                _ = errors.fileHandleForReading.readDataToEndOfFile()
                guard process.terminationStatus == 0 || !data.isEmpty else {
                    continuation.resume(returning: .unavailable("Claude isn\u{2019}t signed in or couldn\u{2019}t answer"))
                    return
                }
                continuation.resume(returning: Self.answer(fromOutput: data))
            }
        }
    }
}

/// The Assistant's work done by Claude: each thread's full text in, a contents phrase, kind and dated items out,
/// in batches; and answers to questions about a few threads.
struct ClaudeAssistant: Sendable {
    let runner: any ClaudeRunning

    /// Threads per call (a few calls rather than one per email); the first call takes fewer, to show something sooner.
    static let batchSize = 8
    static let firstBatchSize = 4
    /// Each thread's text is capped at about this many words.
    static let wordLimit = 4000

    static let system = """
    You read a person's recent emails and write their day planner. For each email thread, write a short phrase \
    (3 to 8 words) saying what needs doing or what it is, starting with the sender's first name or the company \
    and an em dash, for example "Antonella — confirm new launch date" rather than restating the subject. Decide its \
    kind: needsReply if the sender asks the reader something or waits on them; fromPerson for other mail from a \
    person; update for newsletters and automated updates; receipt for receipts, orders, bills, shipping and account \
    notices. List dated items from the full text: meetings, calls, deadlines, deliveries, events, tickets and \
    promised follow-ups, each with a 3 to 8 word phrase, its day (YYYY-MM-DD) and time (HH:MM, 24-hour, or empty). \
    Mark an item confident only when the day is clearly stated or clearly implied. Never invent anything.
    """

    static let schema = """
    {"type":"object","properties":{"threads":{"type":"array","items":{"type":"object","properties":{\
    "id":{"type":"string"},"phrase":{"type":"string"},\
    "kind":{"type":"string","enum":["needsReply","fromPerson","update","receipt"]},\
    "items":{"type":"array","items":{"type":"object","properties":{"phrase":{"type":"string"},"date":{"type":"string"},\
    "time":{"type":"string"},"confident":{"type":"boolean"}},"required":["phrase","date","time","confident"]}}},\
    "required":["id","phrase","kind","items"]}}},"required":["threads"]}
    """

    /// A thread's readable text: newest message first, quoted replies and signatures removed, capped in words.
    static func text(of messages: [ThreadMessage], limit: Int = wordLimit) -> String {
        var words = 0
        var parts: [String] = []
        for message in messages.reversed() where !message.isDraft {
            let body = message.paragraphs.joined(separator: "\n\n")
            let header = "From: \(message.from) — \(message.date.formatted(date: .abbreviated, time: .shortened))"
            let bodyWords = body.split(whereSeparator: \.isWhitespace)
            let room = limit - words
            guard room > 0 else { break }
            let kept = bodyWords.count > room ? bodyWords.prefix(room).joined(separator: " ") + " …" : body
            parts.append(header + "\n" + kept)
            words += min(bodyWords.count, room)
        }
        return parts.joined(separator: "\n\n---\n\n")
    }

    static func prompt(_ batch: [(thread: Assistant.Thread, text: String)], now: Date) -> String {
        "Today is \(now.formatted(date: .complete, time: .shortened)).\n\n" + batch.enumerated().map { index, item in
            "=== Thread \(index + 1) (id \(item.thread.key)) ===\nSubject: \(item.thread.subject)\n\n\(item.text)"
        }.joined(separator: "\n\n")
    }

    private struct Output: Decodable {
        struct Item: Decodable { let phrase: String; let date: String; let time: String; let confident: Bool }
        struct ThreadDigest: Decodable { let id: String; let phrase: String; let kind: String; let items: [Item] }
        let threads: [ThreadDigest]
    }

    /// Digests for a batch, or why Claude couldn't (the caller falls back).
    func digests(_ batch: [(thread: Assistant.Thread, text: String)], now: Date,
                 calendar: Calendar = .current) async -> Result<[String: Assistant.Digest], AssistantUnavailable> {
        let result = await runner.run(prompt: Self.prompt(batch, now: now), system: Self.system, schema: Self.schema)
        guard case .ok(let json) = result else {
            if case .unavailable(let why) = result { return .failure(AssistantUnavailable(reason: why)) }
            return .failure(AssistantUnavailable(reason: "Claude couldn\u{2019}t answer"))
        }
        guard let output = try? JSONDecoder().decode(Output.self, from: Data(json.utf8)) else {
            return .failure(AssistantUnavailable(reason: "Claude\u{2019}s answer couldn\u{2019}t be read"))
        }
        let start = calendar.startOfDay(for: now)
        let horizon = start.addingTimeInterval(Double(Assistant.lookAheadDays + 1) * 86_400)
        var digests: [String: Assistant.Digest] = [:]
        for item in output.threads {
            guard let thread = batch.first(where: { $0.thread.key == item.id })?.thread else { continue }
            let phrase = AppleAssistantModel.clean(item.phrase) ?? Assistant.fallbackPhrase(thread)
            let dated: [Assistant.DatedItem] = item.items.compactMap { entry in
                guard entry.confident, let day = AppleAssistantModel.parse(day: entry.date, time: entry.time, calendar: calendar),
                      day >= start, day < horizon else { return nil }
                return Assistant.DatedItem(phrase: AppleAssistantModel.clean(entry.phrase) ?? phrase, day: day, hasTime: !entry.time.isEmpty)
            }
            digests[item.id] = Assistant.Digest(phrase: phrase, kind: Assistant.Kind(rawValue: item.kind) ?? Assistant.fallbackKind(thread),
                                                items: Array(dated.prefix(4)), byModel: true)
        }
        return .success(digests)
    }

    func answer(_ question: String, from batch: [(thread: Assistant.Thread, text: String)], now: Date) async -> Result<String, AssistantUnavailable> {
        let system = """
        You answer a question about the reader's email using only the emails given. Two or three short sentences, \
        plain prose. If the emails don't say, say so plainly.
        """
        let prompt = Self.prompt(batch, now: now) + "\n\nQuestion: \(question)"
        switch await runner.run(prompt: prompt, system: system, schema: nil) {
        case .ok(let text): return .success(text.trimmingCharacters(in: .whitespacesAndNewlines))
        case .unavailable(let why): return .failure(AssistantUnavailable(reason: why))
        }
    }
}

struct AssistantUnavailable: Error, Equatable { let reason: String }

/// Claude isn't used (tests, demo and stress runs).
struct NoClaude: ClaudeRunning {
    func run(prompt: String, system: String, schema: String?) async -> ClaudeResult { .unavailable("not used here") }
}
