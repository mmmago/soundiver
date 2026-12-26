import SwiftUI

/// The app's sampler window, without a window. Its top bar has "Import" beside "Presets".
struct SamplerPluginView: View {
    let model: AppModel
    /// AudioSuite: Pro Tools' own "Import" is beside "Render".
    let isOffline: Bool
    let chooseSounds: () -> Void
    let leastChanged: () -> Void

    private var sampler: SamplerModel { model.sampler }

    var body: some View {
        let least = SamplerTiling(sampler.layout.arrangement, sampler.moduleState).minimum
        VStack(spacing: 0) {
            SamplerTopBar(model: model, title: "Soundiver Sampler", chooseSounds: isOffline ? nil : chooseSounds)
            SamplerModules(model: model)
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: RGBColor.defaultBackground))
        .modifier(SamplerPluginKeys(model: model))
        .onChange(of: sampler.player.hasNotes) { if !sampler.player.hasNotes { sampler.soundEnded() } }
        .onChange(of: least, initial: true) { leastChanged() }
        .modifier(EffectAlerts(model: model, isSampler: true))
        .alert("Presets", isPresented: Binding { model.samplerPresetError != nil } set: { if !$0 { model.samplerPresetError = nil } }, presenting: model.samplerPresetError) { _ in
        } message: { Text($0) }
        .tint(model.effectiveAccentColor.color)
        .environment(\.editRecorder, sampler)
        .environment(\.customAccentColor, model.effectiveAccentColor)
        .environment(\.waveformHighlightColor, model.effectiveWaveformHighlightColor)
        .onDisappear { sampler.layout.isArranging = false }
    }
}
