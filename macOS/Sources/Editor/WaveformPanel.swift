import SwiftUI

struct WaveformPanel: View {
    let model: AppModel

    var body: some View {
        WaveformEditor(model: model, audioURL: model.activeAudioURL, waveform: model.waveform, portions: model.portions, cursor: model.restingPlayhead,
                       gain: model.settings.linearGain, clipGain: model.settings.clipGain, image: model.settings.image, pitchLine: model.settings.pitchLine, isPlaying: model.player.isPlaying,
                       waveColor: model.effectiveWaveformColor, highlightColor: model.effectiveWaveformHighlightColor,
                       channelNames: model.shownChannelNames, solo: model.soloChannels, showsMonoBadge: model.showsMonoBadge,
                       transcript: model.transcription.source == nil ? nil : model.transcription.transcript,
                       passages: model.shownPassages, heightZoom: model.waveformZoom, showsLines: model.showsLines,
                       showsSpectrogram: model.showsSpectrogram, spectrogramTint: model.effectiveSpectrogramColor, spectrogramOpacity: model.spectrogramOpacity)
            .clipShape(.rect(cornerRadius: 6))

            .overlay {
                if let error = model.waveformError {
                    // Not ContentUnavailableView: its padding is taller than the panel, so it isn't centered.
                    VStack(spacing: 6) {
                        Image(systemName: "waveform.slash")
                            .font(.title)
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 2)
                        Text("Can't show this sound")
                            .font(.headline)
                        Text(error)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.isLoadingPreview && model.waveform == nil {
                    ProgressView("Loading preview…")
                        .controlSize(.small)
                }
            }
    }
}
