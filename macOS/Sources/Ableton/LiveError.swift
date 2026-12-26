import Foundation

enum LiveError: LocalizedError, Equatable {
    case notRunning
    /// Live is running, but Soundiver's control surface doesn't answer. `installed`: it was just written, Live has to start again.
    case notConnected(installed: Bool)
    /// The control surface running in Live is older than Soundiver's: Live has to start again to read the new one.
    case outdated
    case noTrack, frozen(String), refused(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "Ableton Live isn't running."
        case .notConnected(installed: true), .outdated: "Restart Live to load Soundiver's control surface."
        case .notConnected(installed: false): "Choose Soundiver as a Control Surface in Live's settings."
        case .noTrack: "Select an audio track in Live first."
        case .frozen(let track): "“\(track)” is frozen in Live."
        case .refused(let reason): "Live refused: \(reason)"
        }
    }

    /// What to do in Live, when it isn't set up yet.
    var setupSteps: String? {
        let choose = "In Live's Settings, Link, Tempo & MIDI, choose “Soundiver” as a Control Surface in an empty slot, with Input and Output set to None. Live keeps it."
        return switch self {
        case .notConnected(installed: true): "Soundiver put its control surface in Live's User Library. Quit Live and open it again. \(choose)"
        case .notConnected(installed: false): choose
        case .outdated: "Soundiver's control surface changed. Quit Live and open it again to load it."
        default: nil
        }
    }

    var setup: SpotSetup? {
        setupSteps.map { SpotSetup(title: "Set Up Ableton Live", message: $0) }
    }
}
