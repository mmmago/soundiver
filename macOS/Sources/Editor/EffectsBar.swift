import SwiftUI

/// Right under the waveform, as wide as it: the effects the sound goes through, in order, "+ FX" after them, and what is shown over the waveform at the right.
struct EffectsBar: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            EffectChainBar(model: model, chain: model.effects, channels: model.sourceChannels.map(model.settings.channelCount))
            Spacer(minLength: 12)
            LinesButton(model: model)
            SpectrogramButton(model: model)
        }
        .frame(height: 22)
    }
}
