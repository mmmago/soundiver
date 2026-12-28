import AppKit

/// Talks to Soundiver's script in Cubase (`CubaseRemoteScript`).
struct CubaseClient {
    /// Followed by the version, and by the edition of some: "com.steinberg.cubase16".
    static let bundleIdentifierPrefix = "com.steinberg.cubase"

    /// Cubase's own commands, that the script presses.
    enum Key: String { case selectNone, paste, selectionStart, selectionEnd }

    struct State: Decodable, Equatable {
        let track: String
        /// "AudioChannel", or nothing when this version of Cubase doesn't say.
        let kind: String
        /// 0 when it isn't known.
        let channels: Int
        /// The cursor, as Cubase shows it: bars, seconds, timecode…
        let time: String
        /// How many times the cursor has moved.
        let moves: Int
        let playing: Bool
    }

    private struct Hello: Decodable { let version: Int }
    private struct Done: Decodable {}
    /// `isUp`: the last press is over.
    private struct Pressed: Decodable { let presses: Int, isUp: Bool }

    private struct Answer<Result: Decodable>: Decodable {
        let ok: Bool
        let result: Result?
        let error: String?
    }

    private let link: CubaseLink

    static var app: NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier?.hasPrefix(bundleIdentifierPrefix) == true }
    }

    /// `patience`: how long the script has to answer, from the moment the port is there. `link` nil: the real Cubase's.
    static func connect(link: CubaseLink? = nil, patience: Duration = .seconds(8)) async throws -> CubaseClient {
        var since = ContinuousClock.now
        if link == nil {
            guard app != nil else { throw CubaseError.notRunning }
            since = try CubasePort.shared.open()
        }
        let client = CubaseClient(link: link ?? CubasePort.shared.link)
        let deadline = max(since + patience, .now + .seconds(1))
        repeat {
            if let hello: Hello = try await client.ask("hello", timeout: .milliseconds(400)) {
                guard hello.version >= CubaseRemoteScript.version else { throw CubaseError.outdated }
                return client
            }
        } while ContinuousClock.now < deadline
        throw CubaseError.notConnected(installed: false)
    }

    /// nil when Cubase is busy, or doesn't answer any more.
    func state() async throws -> State? { try await ask("state", timeout: .seconds(2)) }

    func press(_ key: Key) async throws {
        func ask(_ command: String) async throws -> Pressed? { try await self.ask(command, ["key": key.rawValue], timeout: .seconds(2)) }
        for _ in 0..<5 {
            guard let before = try await ask("press")?.presses else { continue }
            // Seen by Cubase, also while a window keeps it from running it.
            let deadline = ContinuousClock.now + .milliseconds(500)
            while ContinuousClock.now < deadline {
                if let now = try await ask("key"), now.presses > before, now.isUp { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            // Right after Cubase has found the port, a press can be lost.
            _ = try await ask("release")
            try await Task.sleep(for: .milliseconds(50))
            if let late = try await ask("key"), late.presses > before { return }
        }
        throw CubaseError.refused("its commands don't answer")
    }

    /// Moves the cursor to a time that Cubase gave.
    func locate(_ time: String) async throws { let _: Done? = try await ask("locate", ["time": time], timeout: .seconds(2)) }

    private func ask<Response: Decodable>(_ command: String, _ body: [String: Any] = [:], timeout: Duration) async throws -> Response? {
        var request = body
        request["command"] = command
        guard let data = try await link.exchange(request, timeout: timeout) else { return nil }
        let answer = try JSONDecoder().decode(Answer<Response>.self, from: data)
        guard answer.ok, let result = answer.result else { throw CubaseError.refused(answer.error ?? "unknown error") }
        return result
    }
}
