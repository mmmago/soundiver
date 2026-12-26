import SwiftUI

/// SwiftUI's side of `PillNSSlider`.
struct PillSlider: NSViewRepresentable {
    let title: String
    /// From 0 to 1.
    @Binding var value: Double
    let resetValue: Double
    let text: String
    @Environment(\.waveformHighlightColor) private var highlightColor
    @Environment(\.customAccentColor) private var accentColor
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.editRecorder) private var recorder
    @Environment(\.motionSource) private var motionSource

    func makeNSView(context: Context) -> PillNSSlider { PillNSSlider() }

    func updateNSView(_ slider: PillNSSlider, context: Context) {
        slider.resetValue = resetValue
        slider.text = text
        slider.color = (highlightColor ?? accentColor)?.nsColor ?? .controlAccentColor
        slider.isEnabled = isEnabled
        slider.doubleValue = value
        slider.moved = { value = $0 }
        slider.editing = { [weak recorder] in if $0 { recorder?.beginEdit() } else { recorder?.endEdit() } }
        slider.setAccessibilityLabel(title)
        slider.setAccessibilityValueDescription(text)
        motionSource?.move(slider)
    }
}
