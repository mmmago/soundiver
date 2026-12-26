import SwiftUI

/// SwiftUI's side of `RangeNSSlider`: two ends from 0 to 1.
struct SamplerRangeSlider: NSViewRepresentable {
    let title: String
    let range: SamplerLFO.Range
    let color: NSColor
    /// Small, in a row of the list of modulations.
    var isCompact = false
    var motion: SamplerMotion?
    /// The low end and the high one, as others move them.
    var targets: [SamplerTarget] = []
    let edit: (SamplerLFO.Range) -> Void
    @Environment(\.editRecorder) private var recorder
    @Environment(\.isEnabled) private var isEnabled

    func makeNSView(context: Context) -> RangeNSSlider { RangeNSSlider() }

    func updateNSView(_ slider: RangeNSSlider, context: Context) {
        slider.isCompact = isCompact
        slider.range = range
        slider.color = color
        slider.isEnabled = isEnabled
        slider.setAccessibilityLabel(title)
        if let motion {
            motion.follow(targets[0], by: slider, part: 0) { [weak slider] in slider?.lowMotion = $0 }
            motion.follow(targets[1], by: slider, part: 1) { [weak slider] in slider?.highMotion = $0 }
        }
        slider.moved = edit
        slider.editing = { [weak recorder] in if $0 { recorder?.beginEdit() } else { recorder?.endEdit() } }
    }
}
