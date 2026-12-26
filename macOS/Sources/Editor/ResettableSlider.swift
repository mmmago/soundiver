import SwiftUI

/// Custom hardware fader / slider with upright orientation, waveform-accent glowing indicator, and reset by ⌥-click or double-click.
struct ResettableSlider: NSViewRepresentable {
    @Environment(\.waveformHighlightColor) private var highlightColor
    @Environment(\.customAccentColor) private var accentColor
    @Environment(\.editRecorder) private var recorder
    @Environment(\.motionSource) private var motionSource
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let resetValue: Double
    /// The mark drawn brighter. By default 0, when the range goes below it.
    let neutral: Double?
    let marks: Int
    let axis: Axis
    let format: (Double) -> String

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, resetsTo resetValue: Double = 0, neutral: Double? = nil, marks: Int = 0,
         axis: Axis = .horizontal, format: @escaping (Double) -> String) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.resetValue = resetValue
        self.neutral = neutral ?? (range.contains(0) && range.lowerBound < 0 ? 0 : nil)
        self.marks = marks
        self.axis = axis
        self.format = format
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ResettableNSSlider {
        let slider = ResettableNSSlider()
        slider.isVertical = axis == .vertical
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.step = step
        slider.resetValue = resetValue
        slider.numberOfTickMarks = marks
        slider.neutralValue = neutral
        slider.indicatorColor = (highlightColor ?? accentColor)?.nsColor
        slider.doubleValue = value
        slider.target = context.coordinator
        slider.editing = { [coordinator = context.coordinator] in
            guard let recorder = coordinator.parent.recorder else { return }
            if $0 { recorder.beginEdit() } else { recorder.endEdit() }
        }
        slider.action = #selector(Coordinator.moved)
        slider.setAccessibilityLabel(title)
        slider.setContentHuggingPriority(.defaultLow, for: axis == .vertical ? .vertical : .horizontal)
        return slider
    }

    func updateNSView(_ slider: ResettableNSSlider, context: Context) {
        context.coordinator.parent = self
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.step = step
        slider.resetValue = resetValue
        slider.numberOfTickMarks = marks
        slider.indicatorColor = (highlightColor ?? accentColor)?.nsColor
        if slider.doubleValue != value { slider.doubleValue = value }
        slider.setAccessibilityValueDescription(format(value))
        motionSource?.move(slider)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ResettableNSSlider, context: Context) -> CGSize? {
        if axis == .vertical {
            let height = proposal.height.map { min(max($0, 60), 10_000) } ?? 140
            return CGSize(width: 54, height: height)
        } else {
            let width = proposal.width.map { min(max($0, 60), 10_000) } ?? 200
            return CGSize(width: width, height: 27)
        }
    }

    @MainActor final class Coordinator: NSObject {
        var parent: ResettableSlider
        init(_ parent: ResettableSlider) { self.parent = parent }

        @objc func moved(_ slider: ResettableNSSlider) {
            let stepped = (slider.doubleValue / parent.step).rounded() * parent.step
            let clamped = min(max(stepped, parent.range.lowerBound), parent.range.upperBound)
            slider.doubleValue = clamped
            if parent.value != clamped { parent.value = clamped }
        }
    }
}
