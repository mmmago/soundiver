/// One plugin of a pass, and how the channels go through it.
struct EffectStage: @unchecked Sendable {
    let processor: any EffectProcessor
    /// A mono sound through a plugin that only takes stereo: the same on both sides, then both sides at half level.
    let throughStereo: Bool
}
