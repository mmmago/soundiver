import SwiftUI

/// Left of `SpectrogramButton`: shows or hides the clip gain and pitch lines over the waveform. Lit in the color of the pitch line. Hidden, they can't be changed, but what was drawn is still heard and spotted: a dot says so.
struct LinesButton: View {
    @Bindable var model: AppModel

    /// The first one came with macOS 15.1.
    private static let symbol = if #available(macOS 15.1, *) { "waveform.path.ecg.magnifyingglass" } else { "waveform.path.ecg" }

    var body: some View {
        let hidesSomething = !model.showsLines && !(model.settings.clipGain.isEmpty && model.settings.pitchLine.isEmpty)
        WaveformToggle(title: "Clip Gain and Pitch Lines", symbol: Self.symbol, tint: .orange, isOn: $model.showsLines, hidesSomething: hidesSomething,
                       help: model.showsLines ? "Hide the clip gain and pitch lines"
                           : hidesSomething ? "Show the clip gain and pitch lines: this sound has some, which are still heard"
                           : "Show the clip gain and pitch lines. ⌘-click over the waveform's middle then adds a gain point, ⌥-click a pitch point.")
    }
}
