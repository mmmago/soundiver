import SwiftUI

/// Decodes an MS recording (middle and sides) to left and right. Orange when on, gray when off. Only for two channels.
struct MidSideButton: View {
    @Binding var isOn: Bool
    let isAvailable: Bool

    private var isActive: Bool { isOn && isAvailable }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Text("MS")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: 30, height: 20)
                .background(isActive ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 5))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .opacity(isAvailable ? 1 : 0.5)
        .help(isAvailable
              ? "Decode MS: the first channel is the middle, the second the sides. They're heard, shown and spotted as left and right. The sound file isn't changed."
              : "Decode MS: only for stereo files")
        .accessibilityLabel("Decode MS")
        .accessibilityValue(isActive ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}
