import SwiftUI

/// The pitch slider: semitones, on steps of one; with ⌃, ten times finer, on steps of a hundredth; with ⌘, the speed change
/// (`SpeedChange`), its thumb lit green, then a green mark in the groove while it isn't at rest. While one of them is dragged, or its
/// key held over the slider, `shown` says which, so that the value beside it can say it.
struct PitchSlider: NSViewRepresentable {
    @Environment(\.waveformHighlightColor) private var highlightColor
    @Environment(\.customAccentColor) private var accentColor
    @Environment(\.editRecorder) private var recorder
    @Binding var semitones: Double
    @Binding var speed: SpeedChange
    @Binding var shown: ResettableNSSlider.Hand?

    static let range = -24.0...24.0
    /// The steps of ⌃, in semitones.
    static let fineStep = 0.01

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ResettableNSSlider {
        let slider = ResettableNSSlider()
        slider.minValue = Self.range.lowerBound
        slider.maxValue = Self.range.upperBound
        slider.step = 1
        slider.resetValue = 0
        slider.numberOfTickMarks = 5
        slider.neutralValue = 0
        slider.fineScale = 0.1
        slider.secondRange = -1...1
        slider.secondReset = 0
        slider.target = context.coordinator
        slider.editing = { [coordinator = context.coordinator] in
            guard let recorder = coordinator.parent.recorder else { return }
            if $0 { recorder.beginEdit() } else { recorder.endEdit() }
        }
        slider.action = #selector(Coordinator.moved)
        slider.secondAction = #selector(Coordinator.sped)
        slider.shownChanged = { [coordinator = context.coordinator] in coordinator.parent.shown = $0 }
        slider.setAccessibilityLabel("Pitch")
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        update(slider)
        return slider
    }

    func updateNSView(_ slider: ResettableNSSlider, context: Context) {
        context.coordinator.parent = self
        update(slider)
    }

    private func update(_ slider: ResettableNSSlider) {
        slider.indicatorColor = (highlightColor ?? accentColor)?.nsColor
        if slider.doubleValue != semitones { slider.doubleValue = semitones }
        slider.secondValue = speed.position
        let pitch = PitchControl.text(semitones)
        slider.setAccessibilityValueDescription(speed.isNormal ? pitch : "\(pitch), speed \(speed.text)")
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ResettableNSSlider, context: Context) -> CGSize? {
        CGSize(width: proposal.width.map { min(max($0, 60), 10_000) } ?? 200, height: 27)
    }

    @MainActor final class Coordinator: NSObject {
        var parent: PitchSlider
        init(_ parent: PitchSlider) { self.parent = parent }

        @objc func moved(_ slider: ResettableNSSlider) {
            let step = slider.held == .fine ? PitchSlider.fineStep : 1
            let stepped = ((slider.doubleValue / step).rounded() * step).clamped(PitchSlider.range.lowerBound, PitchSlider.range.upperBound)
            slider.doubleValue = stepped
            if parent.semitones != stepped { parent.semitones = stepped }
        }

        @objc func sped(_ slider: ResettableNSSlider) {
            let speed = SpeedChange(position: slider.secondValue ?? 0)
            // On its steps, also when it stays on the same one.
            slider.secondValue = speed.position
            if speed != parent.speed { parent.speed = speed }
        }
    }
}
