import Foundation

/// What a transcription has done so far.
enum TranscriptionUpdate: Sendable {
    /// How much of the file has been read, from 0 to 1.
    case progress(Double)
    /// Words that were heard, after those of the previous updates.
    case words([TranscriptWord])
}
