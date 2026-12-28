import Foundation

enum ResolveError: LocalizedError, Equatable {
    case notRunning
    /// Before 21.1, it comes without Python.
    case outdated
    /// The free edition, or Studio with its external scripting off. Neither says which.
    case noScripting
    case noProject
    case noTimeline
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "DaVinci Resolve isn't running."
        case .outdated: "Soundiver needs DaVinci Resolve Studio 21.1 or later."
        case .noScripting: "DaVinci Resolve doesn't let Soundiver in."
        case .noProject: "No project is open in DaVinci Resolve."
        case .noTimeline: "Open a timeline in DaVinci Resolve first."
        case .refused(let reason): "DaVinci Resolve refused: \(reason)"
        }
    }

    /// What to do in Resolve, when it isn't ready yet.
    var setup: SpotSetup? {
        guard self == .noScripting else { return nil }
        return SpotSetup(title: "Set Up DaVinci Resolve",
                         message: "Only DaVinci Resolve Studio takes sounds from other apps, the free edition doesn't. In Studio, choose “Local” for “External scripting using”, in Preferences › System › General. If Resolve is still opening, wait until its project is there.")
    }
}
