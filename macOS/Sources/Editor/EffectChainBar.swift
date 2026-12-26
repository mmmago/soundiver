import SwiftUI

/// The effects of a chain, in order, with "+ FX" after them: the main window's, or a track's of the sampler.
struct EffectChainBar: View {
    let model: AppModel
    let chain: EffectChain
    /// Those the effects get. nil: no sound.
    let channels: Int?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(chain.slots) { slot in
                    EffectChip(slot: slot, chain: chain)
                }
                AddEffectButton(model: model, chain: chain, channels: channels)
            }
            .padding(.vertical, 1)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
    }
}
