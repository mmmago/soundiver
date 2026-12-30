import Foundation

/// The Mac's, with the MIDI port, which Windows has to be given.
enum CubaseError: LocalizedError, Equatable {
    case notRunning
    /// Windows doesn't have Soundiver's MIDI port, or an older one.
    case noPort
    /// Cubase is running, but Soundiver's script doesn't answer. `installed`: it was just written, Cubase has to start again.
    case notConnected(installed: Bool)
    /// The script running in Cubase is older than Soundiver's: Cubase has to start again to read the new one.
    case outdated
    case noTrack, playing
    /// It was asked to paste a sound, and nothing came.
    case notPlaced
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "Cubase isn't running."
        case .noPort: "Cubase needs Soundiver's MIDI port."
        case .notConnected(installed: true), .outdated: "Restart Cubase to load Soundiver's script."
        case .notConnected(installed: false): "Soundiver's script isn't loaded in Cubase."
        case .noTrack: "Select an audio track in Cubase first."
        case .playing: "Stop playback in Cubase first."
        case .notPlaced: "Cubase didn't place the sound. Close the window that is open in it, and try again."
        case .refused(let reason): "Cubase refused: \(reason)"
        }
    }

    /// What Cubase does with imported files, in its own settings: Soundiver can neither read them nor change them. The rate of the project can't be
    /// read either: Cubase converts the sounds to it.
    static let importSettings = "In Cubase's Preferences, Editing › Audio, set “On Import Audio Files” to “Use Settings” and turn “Convert and Copy to Project If Needed” on: otherwise Cubase asks about each sound, or plays those of another sample rate at the wrong pitch. If “Enable Follow Tempo” is there, turn it off: it stretches the sounds to the tempo of the project."

    /// Once the port is there.
    static let portAdded = SpotSetup(title: "Set Up Cubase", message: "The MIDI port is there. If Cubase is open, quit it and open it again.\n\nThen, once: \(importSettings)")

    /// What to do in Cubase, when it isn't ready yet.
    var setup: SpotSetup? {
        let message: String? = switch self {
        case .noPort: "Soundiver talks to Cubase through a MIDI port of its own, which only Cubase sees. Windows asks for an administrator to add it, once. Settings → Spot Settings removes it, and so does uninstalling Soundiver."
        case .notConnected(installed: true): "Soundiver put its script in Cubase's MIDI Remote folder. Quit Cubase and open it again to load it.\n\nThen, once: \(Self.importSettings)"
        case .notConnected(installed: false): "Soundiver's script is in Cubase's MIDI Remote folder, but Cubase isn't answering. Quit Cubase and open it again. It has to be Cubase 12 or later, with a project open, and without “Use WinRT MIDI” in Studio › Studio Setup › MIDI Port Setup.\n\nThen, once: \(Self.importSettings)"
        case .outdated: "Soundiver's script for Cubase was updated. Quit Cubase and open it again to load it."
        default: nil
        }
        return message.map { SpotSetup(title: "Set Up Cubase", message: $0, addsPort: self == .noPort) }
    }
}
