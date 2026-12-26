/// A transcription going on, and what it has found so far: it can be shown at any time.
@MainActor
final class TranscriptionJob {
    let request: TranscriptRequest
    var words: [TranscriptWord] = []
    /// How much of the file has been read, from 0 to 1.
    var progress = 0.0
    var task: Task<Void, Never>?

    init(_ request: TranscriptRequest) { self.request = request }
}
