import SwiftUI

/// Above the waveform: playback, pitch, MS decoding, format, the sampler, and the Spot button.
struct TransportBar: View {
    @Bindable var model: AppModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(isCompact: false)
            row(isCompact: true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Compact, it fits in the smallest window: a shorter pitch slider.
    func row(isCompact: Bool) -> some View {
        HStack(spacing: isCompact ? 5 : 14) {
            HStack(spacing: 6) {
                Button(action: model.togglePlayback) {
                    // The two symbols aren't as wide: without a frame, the whole row would move.
                    Label(model.player.isPlaying ? "Stop" : "Play", systemImage: model.player.isPlaying ? "stop.fill" : "play.fill")
                        .labelStyle(.iconOnly)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(BarButtonStyle())
                .help(model.keys.hint("Play or stop", .play))
                .disabled(model.activeAudioURL == nil)
                Toggle("Auto-play", isOn: $model.autoplays)
                    .toggleStyle(BarToggleStyle())
                    .help("Play sounds as soon as they are selected")
            }
            Divider()
            PitchControl(model: model, isCompact: isCompact)
            Divider()
            MidSideButton(isOn: $model.settings.decodesMS, isAvailable: model.sourceChannels == 2)
            Divider()
            FormatPicker(format: $model.settings.format)
            Spacer(minLength: 0)
            // Beside each other: where a sound can go.
            SamplerButton(model: model)
            Divider()
            SpotButton(model: model)
        }
    }
}
