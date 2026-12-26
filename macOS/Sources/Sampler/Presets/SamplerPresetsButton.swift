import SwiftUI

/// In the top bar of the sampler, at the right of "Layout".
struct SamplerPresetsButton: View {
    let model: AppModel
    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: {
            SamplerPill(fill: isShown ? AnyShapeStyle(.tint) : nil) {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 10))
                    Text("Presets")
                }
                .foregroundStyle(isShown ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            }
        }
        .buttonStyle(.plain)
        .help("Save the sampler as it's set, without its sounds, bring it back, and share it")
        .popover(isPresented: $isShown, arrowEdge: .bottom) { SamplerPresetsPanel(model: model) }
    }
}
