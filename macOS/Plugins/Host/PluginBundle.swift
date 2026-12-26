import Foundation

// In place of the app's App/SoundiverBundle.swift: here, `Bundle.main` and the standard preferences are the DAW's.

private final class PluginMarker {}

extension Bundle {
    /// The plug-in's own.
    static let soundiver = Bundle(for: PluginMarker.self)
}

extension UserDefaults {
    /// Those of the app: its look.
    nonisolated(unsafe) static let soundiver = UserDefaults(suiteName: AppIdentity.bundleIdentifier) ?? .standard
}
