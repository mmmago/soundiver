import Foundation

// In place of the app's App/SoundiverBundle.swift: here, `Bundle.main` and the standard preferences are the DAW's.

private final class PluginMarker {}

extension Bundle {
    /// The plug-in's own.
    static let soundiver = Bundle(for: PluginMarker.self)
}

extension UserDefaults {
    /// Those of the app: its look, its shortcuts, the effects that are pinned.
    nonisolated(unsafe) static let soundiver = UserDefaults(suiteName: AppIdentity.bundleIdentifier) ?? .standard
    /// How the plug-in's window is, apart from the app's sampler.
    nonisolated(unsafe) static let soundiverPlugin = UserDefaults(suiteName: AppIdentity.bundleIdentifier + ".Sampler") ?? .standard
}
