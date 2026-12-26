import Foundation

enum TranscriptionError: LocalizedError, Equatable {
    /// macOS can transcribe it once the language is downloaded. The language of Parakeet: once it's installed.
    case notDownloaded(Locale)
    case unsupported(String)
    case noChannel(Int)
    case unavailable
    /// Before macOS 26, macOS has no recognizer for long recordings.
    case needsNewerMacOS

    var errorDescription: String? {
        switch self {
        case .notDownloaded(let locale): "\(TranscriptionLanguages.name(of: locale.identifier)) isn't downloaded."
        case .unsupported(let identifier): "macOS can't transcribe \(TranscriptionLanguages.name(of: identifier))."
        case .noChannel(let channel): "The file has no channel \(channel + 1)."
        case .unavailable: "Transcription isn't available on this Mac."
        case .needsNewerMacOS: "Transcription by macOS needs macOS 26 or later. Parakeet can be used in its place."
        }
    }
}
