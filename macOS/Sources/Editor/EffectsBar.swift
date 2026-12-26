import SwiftUI

/// Right under the waveform, as wide as it: the effects the sound goes through, in order, "+ FX" after them, and the search of the transcript at the right.
struct EffectsBar: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            EffectChainBar(model: model, chain: model.effects, channels: model.sourceChannels.map(model.settings.channelCount))
            Spacer(minLength: 12)
            if model.transcription.source != nil, model.transcription.transcript?.words.isEmpty == false || !model.transcription.search.text.isEmpty {
                TranscriptSearchField(model: model)
            }
        }
        .frame(height: 22)
    }
}
