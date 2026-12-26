import Foundation
import SoundiverKit

/// Writes down what is said on one channel of a file, on this PC, with Parakeet.
enum Transcriber {
    /// The words as they are found, with how far it has read. Stops when the task is cancelled.
    /// `passage`: the only part to listen to, in seconds. `isBackground`: after everything else.
    static func transcribe(_ url: URL, channel: Int, language: String, passage: Range<Double>? = nil, isBackground: Bool = false) -> AsyncThrowingStream<TranscriptionUpdate, Error> {
        let (stream, continuation) = AsyncThrowingStream<TranscriptionUpdate, Error>.makeStream()
        let task = Task.detached(priority: isBackground ? .utility : .userInitiated) {
            do {
                try ParakeetTranscriber.run(url, channel: channel, passage: passage) { continuation.yield($0) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// Only macOS's recognizer has one for each language.
    static func supportedLocale(for identifier: String) async -> Locale? { nil }
}
