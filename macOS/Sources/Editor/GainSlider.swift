import SwiftUI

/// The gain fader: steps of 0.5 dB, and with ⌘ the height of the waveform (`WaveformZoom`), its line lit green, then a green mark in the groove while it isn't at 100%.
/// While the zoom is dragged, or ⌘ held over the fader, `shown` says so: the title and the value around it are then the zoom's.
struct GainSlider: NSViewRepresentable {
    @Environment(\.waveformHighlightColor) private var highlightColor
    @Environment(\.customAccentColor) private var accentColor
    @Environment(\.editRecorder) private var recorder
    @Binding var gain: Double
    @Binding var zoom: WaveformZoom
    @Binding var shown: ResettableNSSlider.Hand?

    static let range = -24.0...24.0
    static let step = 0.5

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ResettableNSSlider {
        let slider = ResettableNSSlider()
        slider.isVertical = true
        slider.minValue = Self.range.lowerBound
        slider.maxValue = Self.range.upperBound
        slider.step = Self.step
        slider.numberOfTickMarks = 5
        slider.neutralValue = 0
        slider.secondRange = -1...1
        slider.secondReset = 0
        slider.target = context.coordinator
        slider.editing = { [coordinator = context.coordinator] in
            guard let recorder = coordinator.parent.recorder else { return }
            if $0 { recorder.beginEdit() } else { recorder.endEdit() }
        }
        slider.action = #selector(Coordinator.moved)
        slider.secondAction = #selector(Coordinator.zoomed)
        slider.shownChanged = { [coordinator = context.coordinator] in coordinator.parent.shown = $0 }
        slider.setAccessibilityLabel("Gain")
        slider.setContentHuggingPriority(.defaultLow, for: .vertical)
        update(slider)
        return slider
    }

    func updateNSView(_ slider: ResettableNSSlider, context: Context) {
        context.coordinator.parent = self
        update(slider)
    }

    private func update(_ slider: ResettableNSSlider) {
        slider.indicatorColor = (highlightColor ?? accentColor)?.nsColor
        if slider.doubleValue != gain { slider.doubleValue = gain }
        slider.secondValue = zoom.position
        let text = GainControl.text(gain)
        slider.setAccessibilityValueDescription(zoom.isNormal ? text : "\(text), zoom \(zoom.text)")
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ResettableNSSlider, context: Context) -> CGSize? {
        CGSize(width: 54, height: proposal.height.map { min(max($0, 60), 10_000) } ?? 140)
    }

    @MainActor final class Coordinator: NSObject {
        var parent: GainSlider
        init(_ parent: GainSlider) { self.parent = parent }

        @objc func moved(_ slider: ResettableNSSlider) {
            let stepped = ((slider.doubleValue / GainSlider.step).rounded() * GainSlider.step).clamped(GainSlider.range.lowerBound, GainSlider.range.upperBound)
            slider.doubleValue = stepped
            if parent.gain != stepped { parent.gain = stepped }
        }

        @objc func zoomed(_ slider: ResettableNSSlider) {
            let zoom = WaveformZoom(position: slider.secondValue ?? 0)
            // On its steps, also when it stays on the same one.
            slider.secondValue = zoom.position
            if zoom != parent.zoom { parent.zoom = zoom }
        }
    }
}
