import Foundation

/// An effect of the chain with all its settings: what a preset keeps, and what is rendered when spotting.
struct EffectState: Codable, Equatable, Sendable {
    let plugin: EffectPlugin
    var isBypassed = false
    /// The plugin's own: an Audio Unit's full state as a property list, or a VST3's processor and controller states.
    let state: Data
}
