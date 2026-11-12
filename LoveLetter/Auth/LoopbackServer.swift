import Foundation
import Network

/// One-shot HTTP listener on 127.0.0.1 that captures the OAuth redirect
/// (Google's supported redirect for Desktop app clients).
final class LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoveLetter.LoopbackServer")
    private var continuation: CheckedContinuation<URL, Error>?
    private var pendingResult: Result<URL, Error>?
    private var finished = false
    /// Whether `start()` has returned; only touched on `queue` (where the state handler runs).
    private var startResumed = false

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: params)
    }

    /// Starts listening and returns the bound port.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if !self.startResumed, let port = self.listener.port?.rawValue {
                        self.startResumed = true
                        cont.resume(returning: port)
                    }
                case .failed(let error):
                    if !self.startResumed {
                        self.startResumed = true
                        cont.resume(throwing: error)
                    } else {
                        self.finish(.failure(error))
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.start(queue: queue)
        }
    }

    /// Waits for the browser to hit the redirect URI. Cancelling the task stops the server.
    func waitForRedirect() async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                queue.async {
                    if let result = self.pendingResult {
                        cont.resume(with: result)
                    } else {
                        self.continuation = cont
                    }
                }
            }
        } onCancel: {
            queue.async { self.finish(.failure(CancellationError())) }
        }
    }

    func stop() {
        queue.async { self.finish(.failure(CancellationError())) }
    }

    // MARK: - Private (runs on `queue`)

    private func finish(_ result: Result<URL, Error>) {
        guard !finished else { return }
        finished = true
        listener.cancel()
        if let continuation {
            self.continuation = nil
            continuation.resume(with: result)
        } else {
            pendingResult = result
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let requestLine = request.components(separatedBy: "\r\n").first ?? ""
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2,
                  let url = URL(string: "http://127.0.0.1\(parts[1])"),
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  items.contains(where: { $0.name == "code" || $0.name == "error" })
            else {
                self.respond(connection, status: "404 Not Found", body: "Not found")
                return
            }
            self.respond(connection, status: "200 OK",
                         body: "<html><body><p>You're signed in. You can close this tab and return to LoveLetter.</p></body></html>")
            self.finish(.success(url))
        }
    }

    private func respond(_ connection: NWConnection, status: String, body: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
