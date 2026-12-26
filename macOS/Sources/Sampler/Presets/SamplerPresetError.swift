import Foundation

enum SamplerPresetError: LocalizedError {
    case notAPreset, tooRecent, noName

    var errorDescription: String? {
        switch self {
        case .notAPreset: "This file isn't a preset of the sampler."
        case .tooRecent: "This preset was made with a later version of Soundiver."
        case .noName: "A preset needs a name."
        }
    }
}
