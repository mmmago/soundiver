import SwiftUI

/// "+ FX": the effects installed on the Mac, to add at the end of the chain, and the saved chains.
struct AddEffectButton: View {
    let model: AppModel
    let chain: EffectChain
    let channels: Int?
    @State private var isBrowsing = false

    var body: some View {
        Button {
            isBrowsing = true
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                Text("FX")
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(.quaternary.opacity(0.6), in: .capsule)
            .overlay { Capsule().strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [3, 2])) }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help("Add an Audio Unit or a VST3 effect, or bring a saved chain back")
        .accessibilityLabel("Add Effect")
        .popover(isPresented: $isBrowsing, arrowEdge: .top) {
            EffectBrowser(model: model, chain: chain, channels: channels) { isBrowsing = false }
        }
    }
}
