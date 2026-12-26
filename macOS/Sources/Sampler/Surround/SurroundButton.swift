import SwiftUI

/// At the right end of the effects, opposite "+ FX": opens the surround panel, and purple while it's open. Closed, its name stays purple as long as the sources aren't in plain stereo.
struct SurroundButton: View {
    let sampler: SamplerModel

    var body: some View {
        let isOn = sampler.surround.isShown, purple = Color(nsColor: SurroundColors.panel)
        Button(action: sampler.toggleSurround) {
            SamplerPill(fill: isOn ? AnyShapeStyle(purple) : nil) {
                Text("SURROUND").foregroundStyle(isOn ? AnyShapeStyle(.white) : sampler.surround.isUsed ? AnyShapeStyle(purple) : AnyShapeStyle(.primary))
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("The speakers, and where each track is among them: drag the sources, or have them follow a line")
        .accessibilityLabel("Surround")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}
