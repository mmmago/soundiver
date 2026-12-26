import Foundation

enum LogicError: LocalizedError, Equatable {
    case notRunning
    case notPermitted
    case noProject
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "Logic Pro isn't running."
        case .notPermitted: "Allow Soundiver to control Logic Pro in System Settings."
        case .noProject: "No project is open in Logic Pro."
        case .refused(let reason): "Logic Pro refused: \(reason)"
        }
    }

    var setup: SpotSetup? {
        switch self {
        case .notPermitted:
            SpotSetup(title: "Allow Logic Pro Control",
                      message: "Soundiver sends spotted sounds to Logic Pro through macOS Automation. Open System Settings › Privacy & Security › Automation, find Soundiver, and turn on Logic Pro.")
        default:
            nil
        }
    }
}
