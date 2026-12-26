import Foundation

enum ReaperError: LocalizedError, Equatable {
    case notRunning
    /// REAPER is running, but Soundiver's extension doesn't answer. `installed`: it was just written, REAPER has to start again.
    case notConnected(installed: Bool)
    /// The extension running in REAPER is older than Soundiver's: REAPER has to start again to load the new one.
    case outdated
    case noTrack
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "REAPER isn't running."
        case .notConnected(installed: true), .outdated: "Restart REAPER to load Soundiver's extension."
        case .notConnected(installed: false): "Soundiver's extension isn't loaded in REAPER."
        case .noTrack: "Select a track in REAPER first."
        case .refused(let reason): "REAPER refused: \(reason)"
        }
    }

    /// What to do in REAPER, when it isn't ready yet.
    var setup: SpotSetup? {
        switch self {
        case .notConnected(installed: true):
            SpotSetup(title: "Set Up REAPER", message: "Soundiver installed its extension in REAPER's UserPlugins folder. Quit REAPER and open it again to load it.")
        case .notConnected(installed: false):
            SpotSetup(title: "Set Up REAPER", message: "Soundiver's extension is in REAPER's UserPlugins folder, but REAPER isn't answering. Quit REAPER and open it again.")
        case .outdated:
            SpotSetup(title: "Set Up REAPER", message: "Soundiver's REAPER extension was updated. Quit REAPER and open it again to load it.")
        default:
            nil
        }
    }
}
