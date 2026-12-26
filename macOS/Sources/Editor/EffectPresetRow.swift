import SwiftUI

/// A saved chain in the list of "+ FX": a click brings it back. The bin, shown on hover, asks for a second click.
struct EffectPresetRow: View {
    let preset: EffectPreset
    let load: () -> Void
    let delete: () -> Void
    @State private var isHovered = false
    @State private var isDeleting = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: load) {
                HStack(spacing: 8) {
                    Text(preset.name)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    Text(preset.effects.map(\.plugin.name).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .contentShape(.rect)
            }
            .help("Replace the chain with “\(preset.name)”")
            if isHovered {
                Button {
                    if isDeleting { delete() } else { isDeleting = true }
                } label: {
                    if isDeleting {
                        Text("Delete?").font(.caption).foregroundStyle(.red)
                    } else {
                        Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .help("Delete this preset")
                .accessibilityLabel("Delete Preset")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(isHovered ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
        .padding(.leading, 14)
        .onHover {
            isHovered = $0
            if !$0 { isDeleting = false }
        }
        .contextMenu {
            Button("Delete Preset", role: .destructive, action: delete)
        }
    }
}
