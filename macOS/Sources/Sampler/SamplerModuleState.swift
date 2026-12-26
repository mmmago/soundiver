/// What changes the room that the modules need, besides the user's own sizes.
struct SamplerModuleState: Equatable {
    var isLineShown = true
    var isMixerShown = true
    /// The settings of the grains, under the waveform.
    var showsGrain = false
    /// The modulations in place of the piano ("MOD"), when they aren't a module of their own.
    var showsModulations = false
    /// The modules are being moved: all of them are shown.
    var isArranging = false
}
