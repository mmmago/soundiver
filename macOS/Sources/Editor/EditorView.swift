import SwiftUI

/// The bottom of the window: the transport, the settings, the waveform of the selected file, and the effects.
struct EditorView: View {
    @Bindable var model: AppModel

    /// What the effects add under the waveform: the bottom panel is that much taller, the waveform keeps its height.
    static let effectsHeight: CGFloat = 22 + 8
    static let minHeight: CGFloat = 250 + effectsHeight
    static let idealHeight: CGFloat = 290 + effectsHeight
    static let maxHeight: CGFloat = 600 + effectsHeight

    /// Where the waveform is, so that the effects are right under it.
    @State private var waveformFrame: CGRect?
    /// Where the gain fader is, so that the pan is right under it.
    @State private var gainFrame: CGRect?
    /// What the pan knob turns while it's held: the gain's value says it.
    @State private var turned: KnobNSView.Hand?
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(spacing: 8) {
            TransportBar(model: model)
            FileInfoBar(model: model, waveformTrailingInset: waveformFrame.map { max(0, width - $0.maxX) } ?? 0)
            HStack(spacing: 10) {
                TimeReadouts(model: model)
                GainControl(model: model, knobText: turned.map { $0 == .main ? model.settings.pan.text : model.settings.width.text })
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { gainFrame = $0 }
                WaveformPanel(model: model)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { waveformFrame = $0 }
                VolumeControl(volume: $model.volume)
                MainLevelMeter(model: model)
                    .frame(width: 56)
                    .help("The level of each channel with its gain, and the output of the sampler, whatever the listening volume")
            }
            EffectsBar(model: model)
                .padding(.leading, waveformFrame?.minX ?? 0)
                .padding(.trailing, waveformFrame.map { max(0, width - $0.maxX) } ?? 0)
                // Over the row, not in it: nothing moves when it goes.
                .overlay(alignment: .leading) {
                    if let gainFrame {
                        PanKnob(pan: $model.settings.pan, width: $model.settings.width, isEnabled: model.canPan, turned: $turned)
                            .offset(x: gainFrame.midX - PanKnob.size / 2)
                    }
                }
        }
        .coordinateSpace(.named("editor"))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding(10)
    }
}
