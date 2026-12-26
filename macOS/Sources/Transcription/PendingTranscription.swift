import Foundation

/// A file of the library to transcribe, as it was when it was last scanned.
struct PendingTranscription: Sendable {
    let id: Int64
    let path: String
    let channels: Int
    /// The one chosen for it, or nil for the default one.
    let language: String?
    let size: Int64
    let modified: Double
    /// Those to listen to.
    let tracks: TranscribedTracks
    /// Its share of the work: the length of the channels to listen to, in seconds, and for each one what starting the classifier and the recognizer costs,
    /// about as much as 10 s of sound.
    let weight: Double

    var url: URL { URL(filePath: path) }
}
