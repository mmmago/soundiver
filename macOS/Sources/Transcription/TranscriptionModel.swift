import Foundation
import Observation

/// The words of the soloed channel: transcribed once, then kept until the app is closed.
@MainActor @Observable
final class TranscriptionModel {
    enum State: Equatable {
        case idle
        /// How much of the file has been read, from 0 to 1.
        case transcribing(Double)
        case done
        case notDownloaded(String)
        case failed(String)
    }

    private(set) var source: TranscriptSource?
    /// What has been found so far, while it's transcribed.
    private(set) var transcript: Transcript? { didSet { if transcript != oldValue { search.update(in: transcript) } } }
    /// Its text stays from one sound to the next.
    var search = TranscriptSearch()
    private(set) var state = State.idle
    /// The language asked for, "fr_BE".
    private(set) var language: String?

    typealias Transcribe = (URL, _ channel: Int, _ language: String) -> AsyncThrowingStream<TranscriptionUpdate, Error>

    @ObservationIgnored var cache = TranscriptCache()
    /// What the library has, from a whole database that was transcribed (`DatabaseTranscription`).
    @ObservationIgnored var library: (TranscriptRequest) -> Transcript? = { _ in nil }
    @ObservationIgnored private let transcribe: Transcribe
    /// One at a time, so that the sound shown is never slowed down: its own, or else the first of `queue`.
    @ObservationIgnored private var running: TranscriptionJob?
    /// What is likely to be shown next, transcribed in the background.
    @ObservationIgnored private var queue: [TranscriptRequest] = []

    init(transcribe: @escaping Transcribe = { Transcriber.transcribe($0, channel: $1, language: $2) }) {
        self.transcribe = transcribe
    }

    private var shown: TranscriptRequest? {
        guard let source, let language else { return nil }
        return TranscriptRequest(source: source, language: language)
    }

    private func known(_ request: TranscriptRequest) -> Transcript? { cache.transcript(for: request) ?? library(request) }

    /// Shows the words of `source` in `language`, transcribed if they haven't been yet. nil hides them.
    /// What was going on for another sound goes on if it can, until `prepare` says whether it's still of use.
    func show(_ source: TranscriptSource?, language: String, again: Bool = false) {
        guard again || source != self.source || language != self.language else { return }
        self.source = source
        self.language = language
        search.forget()
        transcript = nil
        guard let shown else {
            state = .idle
            return
        }
        if !again, let kept = known(shown) {
            transcript = kept
            state = .done
        } else if !again, let running, running.request == shown {
            // Started in the background: it goes on from there.
            show(running)
        } else {
            state = .transcribing(0)
            transcript = Transcript(language: language)
            start(shown)
        }
    }

    /// Transcribes `requests` in the background, in order, once the sound shown is done. Stops what is for neither.
    func prepare(_ requests: [TranscriptRequest]) {
        queue = requests.filter { $0 != shown }
        if let running, running.request != shown, !queue.contains(running.request) { stop() }
        startNext()
    }

    private func stop() {
        running?.task?.cancel()
        running = nil
    }

    private func startNext() {
        while running == nil, !queue.isEmpty {
            let next = queue.removeFirst()
            if known(next) == nil { start(next) }
        }
    }

    private func start(_ request: TranscriptRequest) {
        stop()
        let job = TranscriptionJob(request)
        running = job
        job.task = Task {
            await run(job)
            guard running === job else { return }
            running = nil
            startNext()
        }
    }

    private func run(_ job: TranscriptionJob) async {
        let (source, language) = (job.request.source, job.request.language)
        // The words are shown a few times a second, not at every piece.
        var lastShown = ContinuousClock.now
        do {
            // Not for each file gone by while an arrow key is held.
            try await Task.sleep(for: .milliseconds(150))
            let stamp = TranscriptCache.Stamp(source.url)
            for try await update in transcribe(source.url, source.channel, language) {
                switch update {
                case .progress(let fraction): job.progress = fraction
                case .words(let found): job.words += found
                }
                if job.request == shown, !Task.isCancelled, ContinuousClock.now - lastShown > .milliseconds(250) {
                    lastShown = .now
                    show(job)
                }
            }
            try Task.checkCancellation()
            let transcript = Transcript(language: language, words: job.words)
            cache.keep(transcript, for: job.request, stamp: stamp)
            guard job.request == shown else { return }
            self.transcript = transcript
            state = .done
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            let isMissingLanguage = if case .notDownloaded? = error as? TranscriptionError { true } else { false }
            if job.request == shown {
                state = isMissingLanguage ? .notDownloaded(language) : .failed(error.localizedDescription)
            }
            if isMissingLanguage { queue.removeAll { $0.language == language } }
        }
    }

    /// What a transcription has found so far.
    private func show(_ job: TranscriptionJob) {
        if transcript?.words.count != job.words.count || transcript?.language != job.request.language {
            transcript = Transcript(language: job.request.language, words: job.words)
        }
        state = .transcribing(job.progress)
    }

    /// After a language was downloaded.
    func retry() {
        guard case .notDownloaded = state, let language else { return }
        show(source, language: language, again: true)
    }
}
