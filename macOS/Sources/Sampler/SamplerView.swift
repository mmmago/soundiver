import SwiftUI

/// The sampler's window: its top bar, and its modules, where the user put them (`SamplerLayout`). At first: at the left, a small piano and how it plays, or the modulations.
/// Beside it, the gain and tuning of the selected track, its waveform, and under them its options and its lines. Then the mixer, and the effects of the track selected.
struct SamplerView: View {
    let model: AppModel

    private var sampler: SamplerModel { model.sampler }

    var body: some View {
        VStack(spacing: 0) {
            // After the buttons of the window, which are over it.
            SamplerTopBar(model: model, title: "Sampler", margin: WindowButtons.leading, end: WindowButtons.trailing)
                .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
            SamplerModules(model: model)
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Color(nsColor: RGBColor.defaultBackground), ignoresSafeAreaEdges: .all)
        .modifier(SamplerKeys(model: model))
        .onChange(of: sampler.player.hasNotes) { if !sampler.player.hasNotes { sampler.soundEnded() } }
        .modifier(EffectAlerts(model: model, isSampler: true))
        .alert("Presets", isPresented: Binding { model.samplerPresetError != nil } set: { if !$0 { model.samplerPresetError = nil } }, presenting: model.samplerPresetError) { _ in
        } message: { Text($0) }
        .onOpenURL(perform: model.openSamplerPreset)
        .tint(model.effectiveAccentColor.color)
        // ⌘Z is for its own controls.
        .environment(\.editRecorder, sampler)
        .environment(\.customAccentColor, model.effectiveAccentColor)
        .environment(\.waveformHighlightColor, model.effectiveWaveformHighlightColor)
        .onDisappear { sampler.layout.isArranging = false }
    }
}
