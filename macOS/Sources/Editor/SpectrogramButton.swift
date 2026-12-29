import SwiftUI

/// Under the right end of the waveform: shows or hides the spectrogram behind it (`WaveformNSView`), which fades in and out. Lit in the spectrogram's tint.
struct SpectrogramButton: View {
    @Bindable var model: AppModel

    var body: some View {
        WaveformToggle(title: "Spectrogram", symbol: "waveform.badge.magnifyingglass", tint: model.effectiveSpectrogramColor.color, isOn: $model.showsSpectrogram,
                       help: model.showsSpectrogram ? "Hide the spectrogram" : "Show the spectrogram behind the waveform")
    }
}
