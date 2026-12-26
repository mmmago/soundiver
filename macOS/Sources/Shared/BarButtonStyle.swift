import SwiftUI

/// A button with its label in the primary color (white in dark mode), on a gray rounded background: macOS draws the label
/// of its own bordered buttons in gray, which looks disabled. On, it's filled with the accent color.
struct BarButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        BarButtonLabel(label: configuration.label, isOn: isOn, isPressed: configuration.isPressed)
    }
}

/// Reads whether the button is enabled, which a `ButtonStyle` itself can't.
private struct BarButtonLabel<Label: View>: View {
    let label: Label
    let isOn: Bool
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .frame(minHeight: 24)
            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 6))
            .overlay {
                if isPressed {
                    RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.12))
                }
            }
            .contentShape(.rect(cornerRadius: 6))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A toggle shown as a `BarButtonStyle` button, filled with the accent color while on.
struct BarToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
        }
        .buttonStyle(BarButtonStyle(isOn: configuration.isOn))
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}
