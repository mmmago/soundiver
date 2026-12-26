import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import Soundiver

@Suite struct FileDownloadTests {
    /// A server that has one file, in place of the Internet.
    private final class Server: URLProtocol, @unchecked Sendable {
        struct State {
            var file = Data()
            var resumes = true
            /// How many bytes it gives before it cuts off, or waits for ever.
            var limit: Int?, hangs = false
            var ranges: [String?] = []
        }
        static let state = Mutex(State())
        static var configuration: URLSessionConfiguration {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [Server.self]
            return configuration
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let range = request.value(forHTTPHeaderField: "Range")
            let state = Self.state.withLock { $0.ranges.append(range); return $0 }
            let start = state.resumes ? range.flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } ?? 0 : 0
            let response = HTTPURLResponse(url: request.url!, statusCode: start > 0 ? 206 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: state.file[start..<min(state.file.count, start + (state.limit ?? .max / 2))])
            if !state.hangs { client?.urlProtocolDidFinishLoading(self) }
        }
    }

    @Test func downloadsGoOnAndAreChecked() async throws {
        let scratch = try Scratch()
        let content = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }), target = scratch.url.appending(path: "model.part")
        let sum = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        func fetch(_ sum: String, progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws {
            try await FileDownload.fetch(URL(string: "https://example.invalid/model")!, to: target, length: Int64(content.count), sha256: sum, configuration: Server.configuration, progress: progress)
        }
        // Cut off: what came stays, and it goes on from there.
        Server.state.withLock { $0 = .init(file: content, limit: 100_000) }
        await #expect(throws: ParakeetError.self) { try await fetch(sum) }
        #expect(try Data(contentsOf: target) == content.prefix(100_000))
        Server.state.withLock { $0.limit = nil }
        let last = Mutex<Int64>(0)
        try await fetch(sum) { there in last.withLock { $0 = there } }
        #expect(try Data(contentsOf: target) == content && last.withLock { $0 } == 300_000)
        #expect(Server.state.withLock { $0.ranges } == [nil, "bytes=100000-"])
        // Already whole: only checked.
        try await fetch(sum)
        #expect(Server.state.withLock { $0.ranges.count } == 2)
        // A server that gives all of it again.
        try content.prefix(50_000).write(to: target)
        Server.state.withLock { $0.resumes = false }
        try await fetch(sum)
        #expect(try Data(contentsOf: target) == content)
        // Not what was expected: nothing of it stays.
        await #expect(throws: ParakeetError.self) { try await fetch("00") }
        #expect(!FileManager.default.fileExists(atPath: target.path))
        // Stopped.
        Server.state.withLock { $0 = .init(file: content, limit: 1000, hangs: true) }
        let task = Task { try await fetch(sum) }
        for _ in 0..<100 where (try? Data(contentsOf: target).count) != 1000 { try await Task.sleep(for: .milliseconds(20)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try Data(contentsOf: target).count == 1000)
    }
}
