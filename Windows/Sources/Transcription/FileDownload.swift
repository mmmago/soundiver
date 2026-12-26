import Foundation
import SoundiverKit
import SDPlatform

/// A large file taken from the Internet: it goes on from what is already there, and is checked once it's whole.
final class FileDownload: @unchecked Sendable {
    private let progress: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var isStopped = false

    private init(progress: @escaping @Sendable (Int64) -> Void) { self.progress = progress }

    /// `progress`: how many bytes are there, on any thread. Stopped or cut off, what is there stays for the next time; what isn't as expected is removed.
    static func fetch(_ source: URL, to file: URL, length: Int64, sha256: String, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let download = FileDownload(progress: progress)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                // It waits for the network: on a thread of its own.
                Thread.detachNewThread { continuation.resume(with: Result { try download.run(source, to: file, length: length, sha256: sha256) }) }
            }
        } onCancel: { download.stop() }
    }

    /// A small one, all of it at once.
    static func data(from source: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result {
                    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: file) }
                    let error = source.absoluteString.withWide { url in file.filePath.withWide { sd_download(url, $0, -1, nil, nil) } }
                    defer { sd_free(error) }
                    if let error { throw ParakeetError(errorDescription: String(cString: error)) }
                    return try Data(contentsOf: file)
                })
            }
        }
    }

    private func stop() { lock.withLock { isStopped = true } }

    private func run(_ source: URL, to file: URL, length: Int64, sha256: String) throws {
        let error = source.absoluteString.withWide { url in
            file.filePath.withWide { path in
                sd_download(url, path, length, Unmanaged.passUnretained(self).toOpaque()) { user, bytes in
                    let download = Unmanaged<FileDownload>.fromOpaque(user!).takeUnretainedValue()
                    download.progress(bytes)
                    return !download.lock.withLock { download.isStopped }
                }
            }
        }
        defer { sd_free(error) }
        if lock.withLock({ isStopped }) { throw CancellationError() }
        if let error { throw ParakeetError(errorDescription: String(cString: error)) }
        var sum = [CChar](repeating: 0, count: 65)
        guard file.filePath.withWide({ sd_sha256($0, &sum) }), String(cString: sum) == sha256 else {
            try? FileManager.default.removeItem(at: file)
            throw ParakeetError(errorDescription: "What was downloaded isn't what was expected. It was removed: try again.")
        }
    }
}
