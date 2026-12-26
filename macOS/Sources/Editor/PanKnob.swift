import SwiftUI

/// The pan (`StereoPan`), and with ⌘ the width (`StereoWidth`), in green: a knob right under the gain fader, on the row of "+ FX". While
/// it's held, or ⌘ is held over it, the gain's value under the fader says the pan or the width instead (`turned`). Only a trace of itself (alpha 0.3) for a sound that hasn't two channels.
struct PanKnob: NSViewRepresentable {
    @Environment(\.waveformHighlightColor) private var highlightColor
    @Environment(\.customAccentColor) private var accentColor
    @Environment(\.editRecorder) private var recorder
    @Binding var pan: StereoPan
    @Binding var width: StereoWidth
    let isEnabled: Bool
    @Binding var turned: KnobNSView.Hand?

    static let size: CGFloat = 22

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> KnobNSView {
        let knob = KnobNSView()
        knob.target = context.coordinator
        knob.editing = { [coordinator = context.coordinator] in
            guard let recorder = coordinator.parent.recorder else { return }
            if $0 { recorder.beginEdit() } else { recorder.endEdit() }
        }
        knob.action = #selector(Coordinator.turned)
        knob.secondAction = #selector(Coordinator.widened)
        knob.shownChanged = { [coordinator = context.coordinator] in coordinator.parent.turned = $0 }
        knob.setAccessibilityLabel("Pan")
        knob.toolTip = "Pan: drag right or up for the right, left or down for the left. ⌥-click or double-click to center it. With ⌘: the stereo width, from mono to 400% (⌘ over the knob shows it)."
        update(knob)
        return knob
    }

    func updateNSView(_ knob: KnobNSView, context: Context) {
        context.coordinator.parent = self
        update(knob)
    }

    private func update(_ knob: KnobNSView) {
        knob.isEnabled = isEnabled
        knob.indicatorColor = (highlightColor ?? accentColor)?.nsColor
        if knob.doubleValue != pan.position { knob.doubleValue = pan.position }
        knob.secondValue = width.position
        knob.setAccessibilityValueDescription(width.isNormal ? pan.text : "\(pan.text), width \(width.text)")
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: KnobNSView, context: Context) -> CGSize? {
        CGSize(width: Self.size, height: Self.size)
    }

    @MainActor final class Coordinator: NSObject {
        var parent: PanKnob
        init(_ parent: PanKnob) { self.parent = parent }

        @objc func turned(_ knob: KnobNSView) {
            parent.pan = StereoPan(knob.doubleValue)
        }

        @objc func widened(_ knob: KnobNSView) {
            let width = StereoWidth(position: knob.secondValue)
            // On its steps, also when it stays on the same one.
            knob.secondValue = width.position
            if width != parent.width { parent.width = width }
        }
    }
}
