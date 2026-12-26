import SwiftUI

/// The small buttons of the sampler, as "+ FX" is: a label in an outline, filled when they're on.
struct SamplerPill<Content: View>: View {
    var fill: AnyShapeStyle?
    /// As wide as it can be, its label cut when it's too long. Otherwise as wide as its label.
    var isWide = false
    @ViewBuilder let content: Content

    /// Plain arcs: the outline of a capsule is drawn with a line too many on its sides.
    private static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .circular) }

    var body: some View {
        content
            .font(.callout)
            .lineLimit(1)
            .fixedSize(horizontal: !isWide, vertical: true)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(fill ?? AnyShapeStyle(.clear), in: Self.shape)
            .overlay { Self.shape.strokeBorder(.tertiary, lineWidth: 1) }
            .contentShape(Self.shape)
    }
}
