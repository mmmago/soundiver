import SwiftUI

/// A knob with its name over it and its value under it. Compact: smaller, with both at its right, and dragged further for the same turn.
struct SamplerKnob: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let resetValue: Double
    let rest: Double?
    let text: String
    let help: String
    let isCompact: Bool
    /// Only the knob: its name and its value are elsewhere.
    let isBare: Bool
    let bareSize: CGFloat
    /// The room of a compact knob's value.
    let valueWidth: CGFloat

    /// `step` 0: any value. `rest`: the value the groove is lit from, the middle by default.
    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, resetsTo resetValue: Double = 0, rest: Double? = nil, text: String, help: String, isCompact: Bool = false, isBare: Bool = false, bareSize: CGFloat = 20, valueWidth: CGFloat = 50) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.resetValue = resetValue
        self.rest = rest
        self.text = text
        self.help = help
        self.isCompact = isCompact
        self.isBare = isBare
        self.bareSize = bareSize
        self.valueWidth = valueWidth
    }

    var body: some View {
        Group {
            if isBare {
                Steady(width: bareSize, height: bareSize) { Knob(knob: self) }
            } else if isCompact {
                HStack(spacing: 4) {
                    Steady(width: 22, height: 22) { Knob(knob: self) }
                    VStack(alignment: .leading, spacing: 0) {
                        name
                        // Nothing moves beside it while its value changes.
                        value(width: valueWidth)
                    }
                }
            } else {
                VStack(spacing: 4) {
                    name
                    Steady(width: 36, height: 36) { Knob(knob: self) }
                    value(width: 46, alignment: .center)
                }
                .frame(width: 46)
            }
        }
        .font(.caption)
        .help(help + " ⌥-click or double-click to reset.")
    }

    private var name: some View { Text(title).foregroundStyle(.secondary).lineLimit(1).fixedSize() }

    private func value(width: CGFloat, alignment: Alignment = .leading) -> some View {
        Steady(width: width, height: 14, alignment: alignment) {
            Text(text)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// SwiftUI's side of `KnobNSView`.
    private struct Knob: NSViewRepresentable {
        @Environment(\.waveformHighlightColor) private var highlightColor
        @Environment(\.customAccentColor) private var accentColor
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.editRecorder) private var recorder
        @Environment(\.motionSource) private var motionSource
        let knob: SamplerKnob

        func makeCoordinator() -> Coordinator { Coordinator(knob) }

        func makeNSView(context: Context) -> KnobNSView {
            let view = KnobNSView()
            if knob.isCompact || knob.isBare { view.dragLength = knob.isBare ? 300 : 500 }
            view.target = context.coordinator
            view.action = #selector(Coordinator.turned)
            view.editing = { [coordinator = context.coordinator] in
                if $0 { coordinator.recorder?.beginEdit() } else { coordinator.recorder?.endEdit() }
            }
            view.setAccessibilityLabel(knob.title)
            return view
        }

        func updateNSView(_ view: KnobNSView, context: Context) {
            context.coordinator.knob = knob
            context.coordinator.recorder = recorder
            view.minValue = knob.range.lowerBound
            view.maxValue = knob.range.upperBound
            view.step = knob.step
            view.resetValue = knob.resetValue
            view.restValue = knob.rest
            view.isEnabled = isEnabled
            view.indicatorColor = (highlightColor ?? accentColor)?.nsColor
            if view.doubleValue != knob.value { view.doubleValue = knob.value }
            view.setAccessibilityValueDescription(knob.text)
            motionSource?.move(view)
        }

        @MainActor final class Coordinator: NSObject {
            var knob: SamplerKnob
            var recorder: (any EditRecorder)?
            init(_ knob: SamplerKnob) { self.knob = knob }

            @objc func turned(_ view: KnobNSView) { knob.value = view.doubleValue }
        }
    }
}
