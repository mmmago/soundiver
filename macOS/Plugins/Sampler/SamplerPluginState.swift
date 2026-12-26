import Foundation

/// What a project keeps of the Sampler: a preset, as the user's own, and the sounds.
struct SamplerPluginState: Codable {
    static let latestVersion = 1
    var version = Self.latestVersion
    /// `SamplerPreset.encoded`.
    var preset: Data
    /// By the place of their track in the mixer. nil: it has none.
    var sounds: [PluginSounds.Sound?]
    /// The place of the track shown, the master's being the last.
    var selection = 0
}
