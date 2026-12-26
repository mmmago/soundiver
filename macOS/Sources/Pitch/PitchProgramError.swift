import Foundation

enum PitchProgramError: LocalizedError, Equatable {
    case notFound(String), failed(String, Int32, String), noOutput(String), changedFormat(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let name): name.isEmpty ? "No pitch program is chosen, in Settings > Edit." : "The program “\(name)” can't be found. Choose it again in Settings > Edit."
        case .failed(let name, let status, let message): "“\(name)” stopped with error \(status)" + (message.isEmpty ? "." : ": \(message)")
        case .noOutput(let name): "“\(name)” didn't write its output file. Check its arguments in Settings > Edit."
        case .changedFormat(let name): "“\(name)” changed the sample rate or the number of channels."
        }
    }
}
