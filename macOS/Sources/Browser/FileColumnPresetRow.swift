import SwiftUI

/// A preset in `FileColumnsMenu`: a click shows its columns. The user's own can be deleted, with the cross that shows under the mouse.
struct FileColumnPresetRow: View {
    let preset: FileColumnPreset
    let isShown: Bool
    let show: () -> Void
    let remove: () -> Void
    @State private var isHovered = false

    private var isBuiltIn: Bool { FileColumnPreset.builtIn.contains(preset) }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: show) {
                HStack(spacing: 6) {
                    Image(systemName: isShown ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isShown ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    Text(preset.name)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(preset.columns.map(\.longTitle).joined(separator: ", "))
            .accessibilityAddTraits(isShown ? .isSelected : [])
            if !isBuiltIn {
                Button("Delete “\(preset.name)”", systemImage: "xmark", action: remove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Delete this preset. The columns shown stay.")
                    .opacity(isHovered ? 1 : 0)
            }
        }
        .padding(.vertical, 2)
        .onHover { isHovered = $0 }
    }
}
