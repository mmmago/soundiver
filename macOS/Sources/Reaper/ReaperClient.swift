import AppKit

/// Talks to Soundiver's extension in REAPER (`ReaperPlugin`): one line of JSON per request, one per answer.
/// It answers from REAPER's main thread timer (~30 times a second).
final class ReaperClient {
    static let bundleIdentifier = "com.cockos.reaper"
    /// The tests use another, to never reach the project open in REAPER.
    static var port: Int { UserDefaults.standard.object(forKey: "reaperPort") == nil ? ReaperPlugin.port : UserDefaults.standard.integer(forKey: "reaperPort") }

    private let socket: LineSocket

    private struct Hello: Decodable { let version: Int }

    private struct Answer<Result: Decodable>: Decodable {
        let ok: Bool
        let result: Result?
        let error: String?
    }

    private init(socket: LineSocket) { self.socket = socket }

    /// Connects, checks the extension version, runs `body` and disconnects.
    static func connect<Result>(port: Int = port, _ body: (ReaperClient) async throws -> Result) async throws -> Result {
        let reaper = try open(port: port)
        let hello: Hello = try reaper.send("hello")
        guard hello.version >= ReaperPlugin.version else { throw ReaperError.outdated }
        return try await body(reaper)
    }

    private static func open(port: Int) throws -> ReaperClient {
        guard let socket = LineSocket(port: port) else {
            let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
            throw isRunning ? ReaperError.notConnected(installed: false) : ReaperError.notRunning
        }
        return ReaperClient(socket: socket)
    }

    func send<Response: Decodable>(_ command: String, _ body: [String: Any] = [:], timeout: Duration = .seconds(10)) throws -> Response {
        var request = body
        request["command"] = command
        let data = try JSONSerialization.data(withJSONObject: request)
        let answer: Data
        do { answer = try socket.exchange(data, timeout: timeout) } catch {
            throw ReaperError.refused(error == .noAnswer ? "no answer" : "the connection to REAPER was lost")
        }
        let decoded = try JSONDecoder().decode(Answer<Response>.self, from: answer)
        guard decoded.ok, let result = decoded.result else { throw ReaperError.refused(decoded.error ?? "unknown error") }
        return result
    }
}
