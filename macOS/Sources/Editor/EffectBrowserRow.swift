import SwiftUI

/// An effect in the list: a click adds it. The pin, shown on hover or once pinned, puts it at the top of the list.
struct EffectBrowserRow: View {
    let plugin: EffectPlugin
    let isPinned: Bool
    let pin: (Bool) -> Void
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 8) {
                Text(plugin.name)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if !plugin.category.isEmpty {
                    Text(plugin.category)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(plugin.format.title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: .rect(cornerRadius: 3))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isHovered ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .leading) {
            if isPinned || isHovered {
                Button {
                    pin(!isPinned)
                } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10))
                        .foregroundStyle(isPinned ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .frame(width: 18, height: 18)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(isPinned ? "Unpin" : "Pin to the top of the list")
                .offset(x: -18)
            }
        }
        .padding(.leading, 14)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(isPinned ? "Unpin" : "Pin to Top") { pin(!isPinned) }
        }
    }
}
