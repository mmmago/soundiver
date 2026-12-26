import Foundation

/// The recognizer: read once for all that is transcribed (it takes about a second, and 700 MB of memory), and let go of a minute after it was last used.
final class Parakeet: @unchecked Sendable {
    static let shared = Parakeet()

    /// With more, it doesn't go any faster, or goes slower.
    private static let threads = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))

    private let lock = NSLock()
    private var recognizer: OpaquePointer?
    private var users = 0
    /// Counts what was done with it: when it hasn't changed in a minute, nobody needs it.
    private var uses = 0

    /// The words of a passage of at most half a minute, at 16 kHz, that starts at `start` in the file.
    func words(in samples: UnsafePointer<Float>, count: Int, start: Double) throws -> [TranscriptWord] {
        let recognizer = try borrow()
        defer { giveBack() }
        guard let text = sd_recognizer_read(recognizer, samples, Int32(count), start) else { throw TranscriptionError.unavailable }
        defer { free(text) }
        return TranscriptWord.words(from: String(cString: text).split(separator: "\n").compactMap(Self.piece))
    }

    /// "1200 1360  word": when it starts and ends, in milliseconds, then its text, with its own space.
    private static func piece(_ line: Substring) -> (text: String, start: Double, end: Double)? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let start = Double(parts[0]), let end = Double(parts[1]) else { return nil }
        return (String(parts[2]), start / 1000, end / 1000)
    }

    private func borrow() throws -> OpaquePointer {
        lock.lock(); defer { lock.unlock() }
        guard ParakeetModel.isInstalled else { throw TranscriptionError.notDownloaded(Locale(identifier: TranscriptionEngine.parakeetLanguage)) }
        if recognizer == nil { recognizer = sd_recognizer_create(ParakeetModel.folder.path(percentEncoded: false), Int32(Self.threads)) }
        guard let recognizer else { throw TranscriptionError.unavailable }
        users += 1
        uses += 1
        return recognizer
    }

    private func giveBack() {
        lock.lock(); defer { lock.unlock() }
        users -= 1
        let uses = uses
        if users == 0 { DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 60) { self.release(ifStill: uses) } }
    }

    /// nil: whatever was done, as its files are to be removed.
    func release(ifStill uses: Int?) {
        lock.lock(); defer { lock.unlock() }
        guard users == 0, uses == nil || uses == self.uses, let recognizer else { return }
        sd_recognizer_release(recognizer)
        self.recognizer = nil
    }
}
