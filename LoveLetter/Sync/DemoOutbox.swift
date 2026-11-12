import Foundation

/// Demo mode keeps replies and new messages you send in a small file, so they're still in their threads after a
/// relaunch (demo threads have no server to fetch them from).
struct DemoOutbox: Codable {
    struct Sent: Codable {
        let threadKey: String
        let id: String
        let to: String
        let date: Date
        let body: String
    }

    var sent: [Sent] = []
    /// Each thread's original last date (its demo script is anchored to it).
    var anchors: [String: Date] = [:]

    /// Where it's saved; nil keeps it in memory only (tests, stress mode).
    nonisolated(unsafe) static var fileURL: URL? = LaunchMode.current.inMemory ? nil :
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DemoOutbox.json")

    static func load() -> DemoOutbox {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let outbox = try? JSONDecoder().decode(DemoOutbox.self, from: data) else { return DemoOutbox() }
        return outbox
    }

    func save() {
        guard let url = Self.fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    func messages(for threadKey: String) -> [ThreadMessage] {
        sent.filter { $0.threadKey == threadKey }.map {
            ThreadMessage(id: $0.id, from: "me", to: $0.to, date: $0.date, bodyText: $0.body)
        }
    }
}
