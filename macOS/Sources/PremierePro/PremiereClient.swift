import AppKit

/// Talks to Soundiver's CEP extension in Adobe Premiere Pro (`PremiereExtension`): one line of JSON per request and answer.
final class PremiereClient {
    static let bundleIdentifierPrefix = "com.adobe.PremierePro"
    /// The tests use another port so they never reach the project open in Premiere Pro.
    static var port: Int {
        UserDefaults.standard.object(forKey: "premierePort") == nil ? PremiereExtension.port : UserDefaults.standard.integer(forKey: "premierePort")
    }

    static var isPremiereRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { ($0.bundleIdentifier ?? "").hasPrefix(bundleIdentifierPrefix) }
    }

    private let socket: LineSocket

    private struct Hello: Decodable { let version: Int }

    private struct Answer<Result: Decodable>: Decodable {
        let ok: Bool
        let result: Result?
        let error: String?
        let code: String?
    }

    private init(socket: LineSocket) { self.socket = socket }

    /// Connects, checks the extension version, runs `body` and disconnects.
    static func connect<Result>(port: Int = port, _ body: (PremiereClient) async throws -> Result) async throws -> Result {
        let premiere = try open(port: port)
        let hello: Hello = try premiere.send("hello")
        guard hello.version >= PremiereExtension.version else { throw PremiereError.outdated }
        return try await body(premiere)
    }

    private static func open(port: Int) throws -> PremiereClient {
        guard let socket = LineSocket(port: port) else {
            throw isPremiereRunning ? PremiereError.notConnected(installed: false) : PremiereError.notRunning
        }
        return PremiereClient(socket: socket)
    }

    func send<Response: Decodable>(_ command: String, _ body: [String: Any] = [:], timeout: Duration = .seconds(15)) throws -> Response {
        var request = body
        request["command"] = command
        let data = try JSONSerialization.data(withJSONObject: request)
        let answer: Data
        do { answer = try socket.exchange(data, timeout: timeout) } catch {
            throw PremiereError.refused(error == .noAnswer ? "no answer" : "the connection to Premiere Pro was lost")
        }
        let decoded = try JSONDecoder().decode(Answer<Response>.self, from: answer)
        guard decoded.ok, let result = decoded.result else {
            switch decoded.code {
            case "noProject": throw PremiereError.noProject
            case "noSequence": throw PremiereError.noSequence
            default: throw PremiereError.refused(decoded.error ?? "unknown error")
            }
        }
        return result
    }
}
