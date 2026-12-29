import SwiftUI

/// A small button right under the end of the waveform, that shows or hides something over it. Lit in `tint` while it's shown.
struct WaveformToggle: View {
    let title: String
    let symbol: String
    let tint: Color
    @Binding var isOn: Bool
    /// What it hides has something in it: a dot says so.
    var hidesSomething = false
    let help: String
    @State private var isHovered = false

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isOn ? AnyShapeStyle(tint) : AnyShapeStyle(isHovered ? .primary : .secondary))
                .frame(width: 30, height: 20)
                .background(isOn ? AnyShapeStyle(tint.opacity(0.16)) : AnyShapeStyle(.quinary), in: .capsule)
                .overlay { Capsule().strokeBorder(isOn ? AnyShapeStyle(tint.opacity(0.5)) : AnyShapeStyle(.separator)) }
                .overlay(alignment: .topTrailing) {
                    if hidesSomething {
                        Circle().fill(.orange).frame(width: 6, height: 6)
                    }
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
