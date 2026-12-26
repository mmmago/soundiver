import Foundation

/// One step to undo in the sampler: the tracks it changed (or the master), as they were before and after, the order they were in, where the sources are in the room, or all of it with a preset.
@MainActor
struct SamplerEditStep {
    var changes: [(before: SamplerTrack, after: SamplerTrack)] = []
    var order: (before: [Int], after: [Int])?
    var room: (before: SurroundState, after: SurroundState)?
    /// A preset also changes the keyboard and the effects: the plugins themselves are kept, as they were left.
    var keyboard: (before: SamplerPreset.Keyboard, after: SamplerPreset.Keyboard)?
    var effects: [(strip: Int, before: [EffectSlot], after: [EffectSlot])] = []

    /// It keeps a sound that was taken out or replaced, or plugins.
    var isClear: Bool { !effects.isEmpty || changes.contains { $0.before.loadID != $0.after.loadID } }

    var isPreset = false

    /// A sound that a step brings back, or takes out again.
    func has(_ loadID: UUID?) -> Bool { changes.contains { $0.before.loadID == loadID || $0.after.loadID == loadID } }

    /// It has come since the step.
    mutating func load(_ content: SamplerTrack.Content, _ loadID: UUID?) {
        for index in changes.indices {
            changes[index].before.load(content, loadID)
            changes[index].after.load(content, loadID)
        }
    }
}
