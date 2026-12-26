import AppKit

/// Talks to SoundCraft's own control server: one line of JSON per request, one per answer, handled on its main thread.
/// SoundCraft only starts it when it's opened with a port, which `enableControl` gives to those opened from then on.
final class SoundCraftClient {
    static let bundleIdentifier = "ai.storyteller.soundcraft"
    static let controlPort = 31420
    /// The tests use another, to never reach the session open in SoundCraft.
    static var port: Int { UserDefaults.standard.object(forKey: "soundcraftPort") == nil ? controlPort : UserDefaults.standard.integer(forKey: "soundcraftPort") }

    private let socket: LineSocket

    private struct Answer<Result: Decodable>: Decodable {
        let ok: Bool
        let result: Result?
        let error: String?
    }

    private init(socket: LineSocket) { self.socket = socket }

    /// Connects, runs `body` and disconnects.
    static func connect<Result>(port: Int = port, _ body: (SoundCraftClient) async throws -> Result) async throws -> Result {
        try await body(try open(port: port))
    }

    private static func open(port: Int) throws -> SoundCraftClient {
        guard let socket = LineSocket(port: port) else {
            let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
            throw isRunning ? SoundCraftError.notConnected : SoundCraftError.notRunning
        }
        return SoundCraftClient(socket: socket)
    }

    // 30 s: hidden (⌘H), macOS slows SoundCraft down, and an answer that takes 10 ms otherwise took up to 7 s.

    /// One of SoundCraft's commands ("file.import_audio"…), as its menus run them, but never with a dialog.
    func execute<Response: Decodable>(_ command: String, _ params: [String: Any], timeout: Duration = .seconds(30)) throws -> Response {
        try send("engine.execute", ["command": command, "params": params], timeout: timeout)
    }

    func send<Response: Decodable>(_ method: String, _ params: [String: Any] = [:], timeout: Duration = .seconds(30)) throws -> Response {
        let data = try JSONSerialization.data(withJSONObject: ["id": 1, "method": method, "params": params])
        let answer: Data
        do { answer = try socket.exchange(data, timeout: timeout) } catch {
            throw SoundCraftError.refused(error == .noAnswer ? "no answer" : "the connection to SoundCraft was lost")
        }
        let decoded = try JSONDecoder().decode(Answer<Response>.self, from: answer)
        guard decoded.ok, let result = decoded.result else { throw SoundCraftError.refused(decoded.error ?? "unknown error") }
        return result
    }
}
