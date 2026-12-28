import Foundation

/// Requests to Cubase's script, and its answers, whichever way they go: `CubasePort`, or a stand-in in the tests.
final class CubaseLink: @unchecked Sendable {
    /// Called with a request in JSON, in plain ASCII.
    private let transmit: @Sendable (Data) -> Void
    private let lock = NSLock()
    private var lastID = 0
    /// nil while it's waited for.
    private var answers: [Int: Data?] = [:]

    init(transmit: @escaping @Sendable (Data) -> Void) { self.transmit = transmit }

    /// An answer, from any thread. One that isn't waited for any more is dropped.
    func receive(_ answer: Data) {
        struct Head: Decodable { let id: Int }
        guard let id = try? JSONDecoder().decode(Head.self, from: answer).id else { return }
        lock.withLock { if answers.keys.contains(id) { answers[id] = .some(answer) } }
    }

    /// nil when no answer came in time.
    func exchange(_ request: [String: Any], timeout: Duration) async throws -> Data? {
        let id = lock.withLock {
            lastID += 1
            answers[lastID] = .some(nil)
            return lastID
        }
        defer { lock.withLock { _ = answers.removeValue(forKey: id) } }
        var request = request
        request["id"] = id
        transmit(Self.ascii(try JSONSerialization.data(withJSONObject: request)))
        let deadline = ContinuousClock.now + timeout
        repeat {
            if let answer = lock.withLock({ answers[id] ?? nil }) { return answer }
            try await Task.sleep(for: .milliseconds(5))
        } while ContinuousClock.now < deadline
        return nil
    }

    /// Everything over 7 bits escaped: MIDI can't carry it.
    private static func ascii(_ json: Data) -> Data {
        Data(String(decoding: json, as: UTF8.self).utf16.flatMap { unit in
            unit < 0x7F ? [UInt8(unit)] : Array(("\\u" + String(format: "%04x", unit)).utf8)
        })
    }
}
