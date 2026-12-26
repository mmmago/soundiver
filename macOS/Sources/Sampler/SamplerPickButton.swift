import SwiftUI

/// One of those of a `SamplerPickPanel`, on a line of its own or beside others.
struct SamplerPickButton: View {
    let title: String
    let short: String?
    let help: String
    let isChosen: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(short ?? title)
                .font(Font(SamplerPickLayout.font))
                .lineLimit(1)
                .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, alignment: short == nil ? .leading : .center)
                .frame(height: SamplerPickLayout.lineHeight)
                .background(isChosen ? AnyShapeStyle(.tint) : isHovered ? AnyShapeStyle(.primary.opacity(0.12)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 3))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        // It may be cut.
        .help(help.isEmpty ? title : "\(title): \(help)")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
