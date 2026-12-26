import AVFoundation
import Speech

/// Writes down what is said on one channel of a file, on this Mac, with macOS's own recognizer or with Parakeet: the language says which one (`TranscriptionEngine`).
enum Transcriber {
    /// The words as they are found, with how far it has read. Stops when the task is cancelled.
    /// `passage`: the only part to listen to, in seconds. `isBackground`: after everything else on the Mac, and ready for the next channel.
    static func transcribe(_ url: URL, channel: Int, language: String, passage: Range<Double>? = nil, isBackground: Bool = false) -> AsyncThrowingStream<TranscriptionUpdate, Error> {
        let (stream, continuation) = AsyncThrowingStream<TranscriptionUpdate, Error>.makeStream()
        let task = Task.detached {
            do {
                guard TranscriptionEngine(language: language) == .macOS else {
                    try ParakeetTranscriber.run(url, channel: channel, passage: passage) { continuation.yield($0) }
                    continuation.finish()
                    return
                }
                guard #available(macOS 26, *) else { throw TranscriptionError.needsNewerMacOS }
                try await run(url, channel: channel, language: language, passage: passage, isBackground: isBackground) { continuation.yield($0) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// The language macOS uses for `identifier`: "fr_LU" may be "fr_FR". nil when there is none.
    static func supportedLocale(for identifier: String) async -> Locale? {
        guard #available(macOS 26, *) else { return nil }
        return await TranscriptionModule.make(for: identifier)?.locale
    }

    @available(macOS 26, *)
    private static func run(_ url: URL, channel: Int, language: String, passage: Range<Double>?, isBackground: Bool,
                            update: @escaping @Sendable (TranscriptionUpdate) -> Void) async throws {
        guard let recognizer = await TranscriptionModule.make(for: language) else { throw TranscriptionError.unsupported(language) }
        let module = recognizer.module
        if try await AssetInventory.assetInstallationRequest(supporting: [module]) != nil { throw TranscriptionError.notDownloaded(recognizer.locale) }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw TranscriptionError.unavailable }

        let sampleRate = try AVAudioFile(forReading: url).processingFormat.sampleRate
        let envelope = SpeechEnvelope(sampleRate: sampleRate, start: passage?.lowerBound ?? 0)
        let analyzer = SpeechAnalyzer(modules: [module], options: isBackground ? .init(priority: .utility, modelRetention: .lingering) : nil)
        let results = Task {
            try await recognizer.forEachResult { text, range in
                // What it has heard has been read: its level is known.
                let words = envelope.refine(words(of: text, in: range))
                if !words.isEmpty { update(.words(words)) }
            }
        }
        let reader = ChannelReader(url: url, channel: channel, format: format, passage: passage, envelope: envelope) { update(.progress($0)) }
        do {
            try await withTaskCancellationHandler {
                if let end = try await analyzer.analyzeSequence(reader) {
                    try Task.checkCancellation()
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
            try await results.value
            try Task.checkCancellation()
        } catch {
            await analyzer.cancelAndFinishNow()
            results.cancel()
            throw error
        }
    }

    /// Each piece of the result with its time, joined into words.
    @available(macOS 26, *)
    static func words(of text: AttributedString, in whole: CMTimeRange) -> [TranscriptWord] {
        let tokens = text.runs.map { run in
            let range = run.audioTimeRange ?? whole
            return (text: String(text[run.range].characters), start: range.start.seconds, end: range.end.seconds)
        }
        return TranscriptWord.words(from: tokens.filter { $0.start.isFinite && $0.end.isFinite })
    }
}
