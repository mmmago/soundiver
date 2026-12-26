import Foundation

/// A chain of effects, in order, with their settings.
struct EffectPreset: Codable, Equatable, Identifiable, Sendable {
    var name: String
    var effects: [EffectState]

    var id: String { name }
}
