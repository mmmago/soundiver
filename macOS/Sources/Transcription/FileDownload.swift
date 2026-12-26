import CryptoKit
import Foundation

/// A large file taken from the Internet: it goes on from what is already there, and is checked once it's whole.
final class FileDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: FileHandle
    /// Only used by the session, one call after the other.
    private var written: Int64
    private var failure: (any Error)?
    private var continuation: CheckedContinuation<Void, any Error>?
    private let progress: @Sendable (Int64) -> Void

    private init(file: FileHandle, written: Int64, progress: @escaping @Sendable (Int64) -> Void) {
        self.file = file
        self.written = written
        self.progress = progress
    }

    /// `progress`: how many bytes are there, on any thread. Stopped or cut off, what is there stays for the next time; what isn't as expected is removed.
    @concurrent static func fetch(_ source: URL, to file: URL, length: Int64, sha256: String, configuration: URLSessionConfiguration = .ephemeral,
                                  progress: @escaping @Sendable (Int64) -> Void) async throws {
        let path = file.path(percentEncoded: false)
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        var there = Int64(try handle.seekToEnd())
        if there > length {
            try handle.truncate(atOffset: 0)
            there = 0
        }
        if there < length {
            let download = FileDownload(file: handle, written: there, progress: progress)
            try await download.run(source, from: there, configuration: configuration)
            guard download.written == length else { throw ParakeetError(errorDescription: "The download was cut off. Try again: it goes on from there.") }
        }
        guard try checksum(of: handle) == sha256 else {
            try? FileManager.default.removeItem(at: file)
            throw ParakeetError(errorDescription: "What was downloaded isn't what was expected. It was removed: try again.")
        }
    }

    /// A small one, all of it at once.
    @concurrent static func data(from source: URL) async throws -> Data {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: source)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ParakeetError(errorDescription: "The server answered with an error (\(status)).") }
        return data
    }

    private func run(_ source: URL, from start: Int64, configuration: URLSessionConfiguration) async throws {
        var request = URLRequest(url: source)
        if start > 0 { request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                continuation = $0
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    private static func checksum(of file: FileHandle) throws -> String {
        try file.seek(toOffset: 0)
        var hash = SHA256()
        while let block = try autoreleasepool(invoking: { try file.read(upToCount: 4 << 20) }), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            switch status {
            case 206: break
            case 200:
                // All of it, whatever was asked for.
                try file.truncate(atOffset: 0)
                written = 0
            default: throw ParakeetError(errorDescription: "The server answered with an error (\(status)).")
            }
            return .allow
        } catch {
            failure = error
            return .cancel
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            try file.write(contentsOf: data)
            written += Int64(data.count)
            progress(written)
        } catch {
            // A full disk, most of the time.
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let isStopped = (error as? URLError)?.code == .cancelled
        if let error = failure ?? (isStopped ? CancellationError() : error) {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
        continuation = nil
    }
}
