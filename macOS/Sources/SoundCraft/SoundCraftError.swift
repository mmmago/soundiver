import Foundation

enum SoundCraftError: LocalizedError, Equatable {
    case notRunning
    /// SoundCraft is running, but was opened without its control server.
    case notConnected
    case noTrack
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "SoundCraft isn't running."
        case .notConnected: "Quit SoundCraft and open it again to let Soundiver in."
        case .noTrack: "Select an audio track in SoundCraft first."
        case .refused(let reason): "SoundCraft refused: \(reason)"
        }
    }

    /// What to do in SoundCraft, when it isn't ready yet.
    var setup: SpotSetup? {
        guard self == .notConnected else { return nil }
        return SpotSetup(title: "Set Up SoundCraft",
                         message: "SoundCraft only takes sounds from other apps when it's opened with its control port, which Soundiver has just turned on. Save your session, quit SoundCraft and open it again. After you log out or restart the Mac, open Soundiver before SoundCraft.")
    }
}
