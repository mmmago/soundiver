import AppKit

/// Talks to Soundiver's control surface in Ableton Live (`LiveRemoteScript`): one line of JSON per request, one per answer.
/// It answers from Live's main thread, about ten times a second.
final class LiveClient {
    static let bundleIdentifier = "com.ableton.live"
    /// The tests use another, to never reach the Live Set that is open.
    static var port: Int { UserDefaults.standard.object(forKey: "livePort") == nil ? LiveRemoteScript.port : UserDefaults.standard.integer(forKey: "livePort") }

    private let socket: LineSocket

    private struct Hello: Decodable { let version: Int }

    private struct Answer<Result: Decodable>: Decodable {
        let ok: Bool
        let result: Result?
        let error: String?
    }

    private init(socket: LineSocket) { self.socket = socket }

    /// Connects, runs `body` and disconnects. A control surface older than Soundiver's is refused.
    static func connect<Result>(port: Int = port, _ body: (LiveClient) async throws -> Result) async throws -> Result {
        let live = try open(port: port)
        let hello: Hello = try live.send("hello")
        guard hello.version >= LiveRemoteScript.version else { throw LiveError.outdated }
        return try await body(live)
    }

    private static func open(port: Int) throws -> LiveClient {
        guard let socket = LineSocket(port: port) else {
            let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
            throw isRunning ? LiveError.notConnected(installed: false) : LiveError.notRunning
        }
        return LiveClient(socket: socket)
    }

    func send<Response: Decodable>(_ command: String, _ body: [String: Any] = [:], timeout: Duration = .seconds(10)) throws -> Response {
        var request = body
        request["command"] = command
        let data = try JSONSerialization.data(withJSONObject: request)
        let answer: Data
        do { answer = try socket.exchange(data, timeout: timeout) } catch {
            throw LiveError.refused(error == .noAnswer ? "no answer" : "the connection to Live was lost")
        }
        let decoded = try JSONDecoder().decode(Answer<Response>.self, from: answer)
        guard decoded.ok, let result = decoded.result else { throw LiveError.refused(decoded.error ?? "unknown error") }
        return result
    }
}
