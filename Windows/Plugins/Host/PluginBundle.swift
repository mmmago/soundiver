import Foundation
import SoundiverKit

// In place of the app's App/SoundiverBundle.swift: here, `Bundle.main` and the standard preferences are the DAW's.

extension Bundle {
    /// What comes with the plug-in: Contents/Resources.
    static let soundiver = Bundle(url: Bundle.resources) ?? .main
}

extension UserDefaults {
    /// Those of the app: its look. Windows' Foundation names them after the program.
    nonisolated(unsafe) static let soundiver = UserDefaults(suiteName: "Soundiver.exe") ?? .standard
}
