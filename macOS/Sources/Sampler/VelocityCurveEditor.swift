import SwiftUI

/// SwiftUI's side of `VelocityCurveNSView`.
struct VelocityCurveEditor: NSViewRepresentable {
    let sampler: SamplerModel
    @Environment(\.waveformHighlightColor) private var highlightColor

    func makeNSView(context: Context) -> VelocityCurveNSView {
        let view = VelocityCurveNSView()
        view.changed = { [sampler] in sampler.velocityCurve = $0 }
        return view
    }

    func updateNSView(_ view: VelocityCurveNSView, context: Context) {
        view.update(curve: sampler.velocityCurve, last: sampler.lastVelocity, color: highlightColor?.nsColor ?? .controlAccentColor)
    }
}
