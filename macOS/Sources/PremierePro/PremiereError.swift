import Foundation

enum PremiereError: LocalizedError, Equatable {
    case notRunning
    /// Premiere Pro is running, but Soundiver's CEP extension doesn't answer. `installed`: it was just written, Premiere has to restart.
    case notConnected(installed: Bool)
    /// The extension running in Premiere Pro is older than Soundiver's: restart Premiere Pro to reload it.
    case outdated
    case noProject
    case noSequence
    case noTrack
    case locked(String)
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "Premiere Pro isn't running."
        case .notConnected(installed: true), .outdated: "Restart Premiere Pro to load Soundiver's extension."
        case .notConnected(installed: false): "Open Window › Extensions › Soundiver in Premiere Pro."
        case .noProject: "No project is open in Premiere Pro."
        case .noSequence: "Open a sequence in Premiere Pro first."
        case .noTrack: "Target an audio track in Premiere Pro first."
        case .locked(let track): "“\(track)” is locked in Premiere Pro."
        case .refused(let reason): "Premiere Pro refused: \(reason)"
        }
    }

    var setup: SpotSetup? {
        let openPanel = "If it doesn't connect automatically after restarting, open Window › Extensions › Soundiver once in Premiere Pro."
        return switch self {
        case .notConnected(installed: true):
            SpotSetup(title: "Set Up Premiere Pro",
                      message: "Soundiver installed its extension for Premiere Pro and enabled CEP extensions. Quit Premiere Pro and open it again to load it. \(openPanel)")
        case .notConnected(installed: false):
            SpotSetup(title: "Set Up Premiere Pro",
                      message: "Soundiver's extension isn't answering yet. Open Window › Extensions › Soundiver in Premiere Pro (or restart Premiere Pro if it isn't listed yet).")
        case .outdated:
            SpotSetup(title: "Set Up Premiere Pro",
                      message: "Soundiver's Premiere Pro extension was updated. Quit Premiere Pro and open it again to load it.")
        default:
            nil
        }
    }
}
