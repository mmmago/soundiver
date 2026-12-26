import Foundation

/// The channel of a file whose words are shown: the one soloed.
struct TranscriptSource: Hashable, Sendable {
    let url: URL
    let channel: Int
    /// The file in the library, which has the language chosen for it. nil for a sound that isn't in it.
    let fileID: Int64?
}
