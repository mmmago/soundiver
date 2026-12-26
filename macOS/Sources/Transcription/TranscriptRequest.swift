/// The words of a channel, in a language ("fr_BE").
struct TranscriptRequest: Hashable, Sendable {
    let source: TranscriptSource
    let language: String
}
