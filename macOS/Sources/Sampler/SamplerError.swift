import Foundation

enum SamplerError: LocalizedError {
    case tooLong, notLoaded, nothingRecorded

    var errorDescription: String? {
        switch self {
        case .tooLong: "A track of the sampler takes at most \(Int(SampleData.longest / 60)) minutes. Select a portion of the sound and send it."
        case .notLoaded: "The sound isn't loaded yet. Try again in a moment."
        case .nothingRecorded: "Nothing has been played yet. The last minute that the sampler plays is always recorded here."
        }
    }
}
