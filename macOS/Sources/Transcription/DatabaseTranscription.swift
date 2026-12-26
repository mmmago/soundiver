import AVFoundation
import Observation
import Synchronization

/// Transcribes every file of a database, on all its channels or only its mixdown (`TranscribedTracks`), and keeps the words in the library. One database at a time, a few files at once.
/// A file is first checked for speech (`SpeechDetector`): the recognizer only listens where someone speaks. Stopped at any time, it goes
/// on from the files that are left.
@MainActor @Observable
final class DatabaseTranscription {
    /// The words of each channel that has some.
    typealias Transcribe = @Sendable (PendingTranscription, _ language: String, _ progress: @escaping @Sendable (Double) -> Void) async throws -> [Int: [TranscriptWord]]

    /// How far each database is, from 0 to 1, also those waiting for their turn.
    private(set) var progress: [Int64: Double] = [:]
    /// Told when nothing is left, with how many files couldn't be transcribed.
    @ObservationIgnored var finished: (Int64, _ failures: Int) -> Void = { _, _ in }
    @ObservationIgnored var failed: (Int64, any Error) -> Void = { _, _ in }

    private struct Job {
        let database: SoundDatabase
        let language: String
        let tracks: TranscribedTracks
    }

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let transcribe: Transcribe
    @ObservationIgnored private var waiting: [Job] = []
    @ObservationIgnored private var running: (id: Int64, task: Task<Void, Never>)?
    /// The Mac doesn't go to sleep, nor slow the app down in the background, while it works.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    /// Over four, the recognizer doesn't go any faster.
    private nonisolated static let workers = 4

    init(store: LibraryStore, transcribe: @escaping Transcribe = DatabaseTranscription.words) {
        self.store = store
        self.transcribe = transcribe
    }

    /// `language`: for the files that have none of their own, or for all of them when it's Parakeet's.
    func start(_ database: SoundDatabase, language: String, tracks: TranscribedTracks = .all) {
        // Started again while it stops: after that.
        guard running?.id != database.id || running?.task.isCancelled == true, !waiting.contains(where: { $0.database.id == database.id }) else { return }
        // Once done, the bar only comes back if there are new sounds.
        if database.transcription != .done { progress[database.id] = 0 }
        waiting.append(Job(database: database, language: language, tracks: tracks))
        startNext()
    }

    /// Returns once nothing more is written.
    func stop(_ id: Int64) async {
        waiting.removeAll { $0.database.id == id }
        progress[id] = nil
        guard let running, running.id == id else { return }
        running.task.cancel()
        await running.task.value
    }

    private func startNext() {
        guard running == nil else { return }
        guard !waiting.isEmpty else {
            activity.map(ProcessInfo.processInfo.endActivity)
            activity = nil
            return
        }
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Transcribing a database") }
        let job = waiting.removeFirst()
        running = (job.database.id, Task {
            await run(job)
            running = nil
            if !waiting.contains(where: { $0.database.id == job.database.id }) { progress[job.database.id] = nil }
            startNext()
        })
    }

    private func run(_ job: Job) async {
        let id = job.database.id
        let meter = Meter()
        let watcher = Task {
            while !Task.isCancelled {
                if let fraction = meter.fraction { progress[id] = fraction }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        defer { watcher.cancel() }
        do {
            let failures = try await Self.work(job, in: store, meter: meter, transcribe: transcribe)
            try Task.checkCancellation()
            finished(id, failures)
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { failed(id, error) }
        }
    }

    private enum Outcome { case done, missing, failed }

    /// Returns how many files couldn't be transcribed: they're tried again the next time.
    @concurrent private static func work(_ job: Job, in store: LibraryStore, meter: Meter, transcribe: @escaping Transcribe) async throws -> Int {
        let id = job.database.id
        var attempted: Set<Int64> = []
        var failures = 0
        while true {
            // Again at the end: a scan may have found others meanwhile.
            let files = try store.filesToTranscribe(in: id, tracks: job.tracks).filter { attempted.insert($0.id).inserted }
            guard !files.isEmpty else { return failures }
            meter.start(total: try store.transcriptionWeight(in: id, tracks: job.tracks), left: files.reduce(0) { $0 + $1.weight })
            try await withThrowingTaskGroup(of: Outcome.self) { group in
                var next = files.makeIterator()
                func addNext() {
                    guard let file = next.next() else { return }
                    group.addTask(priority: .utility) {
                        let outcome = try await self.transcribe(file, job: job, in: store, with: transcribe) { meter.advance(file, to: $0) }
                        meter.finish(file)
                        return outcome
                    }
                }
                for _ in 0..<workers { addNext() }
                while let outcome = try await group.next() {
                    if outcome == .failed { failures += 1 }
                    addNext()
                }
            }
        }
    }

    private nonisolated static func transcribe(_ file: PendingTranscription, job: Job, in store: LibraryStore, with transcribe: Transcribe,
                                   progress: @escaping @Sendable (Double) -> Void) async throws -> Outcome {
        let language = TranscriptionEngine.language(own: file.language, default: job.language)
        do {
            let words = try await transcribe(file, language, progress)
            try Task.checkCancellation()
            try store.saveTranscripts(words, language: language, of: file)
            return .done
        } catch let error as CancellationError {
            throw error
        } catch {
            try Task.checkCancellation()
            // The disk is gone: the rest would be missing too.
            guard job.database.isReachable else { throw CancellationError() }
            guard FileManager.default.fileExists(atPath: file.path) else { return .missing }
            // The other files in that language would fail too.
            if case .notDownloaded? = error as? TranscriptionError { throw error }
            if error is SQLError { throw error }
            return .failed
        }
    }

    /// The channels of the file to listen to, where someone speaks. A file that can't be read has no words.
    @concurrent nonisolated static func words(of file: PendingTranscription, language: String, progress: @escaping @Sendable (Double) -> Void) async throws -> [Int: [TranscriptWord]] {
        /// The check for speech in the whole work, when there is some.
        let detection = 0.2
        let channels: [Int]
        do {
            let count = Int(try AVAudioFile(forReading: file.url).processingFormat.channelCount)
            channels = file.tracks.channels(of: count, names: file.tracks == .all ? [:] : AudioMetadata.channelNames(of: file.url))
        } catch {
            if FileManager.default.fileExists(atPath: file.path) { return [:] }
            throw error
        }
        let speech = try SpeechDetector.detect(in: file.url, channels: channels) { progress($0 * detection) }
        guard !speech.passages.isEmpty else { return [:] }
        var words: [Int: [TranscriptWord]] = [:]
        for (place, channel) in channels.enumerated() where !speech.silentChannels.contains(channel) {
            // Each one on its own: the recognizer loses words when it jumps from one to the next.
            for (index, passage) in speech.passages.enumerated() {
                for try await update in Transcriber.transcribe(file.url, channel: channel, language: language, passage: passage, isBackground: true) {
                    if case .words(let found) = update { words[channel, default: []] += found }
                }
                // Cancelled, the updates just end.
                try Task.checkCancellation()
                progress(detection + (1 - detection) * (Double(place) + Double(index + 1) / Double(speech.passages.count)) / Double(channels.count))
            }
        }
        return words
    }

    /// Adds up what the workers do.
    private final class Meter: Sendable {
        private struct State {
            var total = 0.0
            var done = 0.0
            /// Those being transcribed.
            var current: [Int64: Double] = [:]
        }
        private let state = Mutex(State())

        /// nil until the files are counted.
        var fraction: Double? {
            state.withLock { $0.total > 0 ? min(1, ($0.done + $0.current.values.reduce(0, +)) / $0.total) : nil }
        }

        func start(total: Double, left: Double) {
            state.withLock { $0 = State(total: total, done: max(0, total - left)) }
        }

        func advance(_ file: PendingTranscription, to fraction: Double) {
            state.withLock { $0.current[file.id] = fraction * file.weight }
        }

        /// Only once for each file: its last channel may already have advanced it to 1.
        func finish(_ file: PendingTranscription) {
            state.withLock {
                $0.current[file.id] = nil
                $0.done += file.weight
            }
        }
    }
}
