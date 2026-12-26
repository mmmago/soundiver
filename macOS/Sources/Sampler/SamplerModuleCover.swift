import SwiftUI

/// Over a module while they're being moved: its name, dragged from anywhere, and a cross that hides it.
struct SamplerModuleCover: View {
    let module: SamplerModule
    let isDragged: Bool
    /// Where the mouse is in it.
    let dragged: (CGPoint) -> Void
    let dropped: () -> Void
    let hide: () -> Void
    @State private var isHovered = false

    /// Of the cross, in the top right corner.
    static let crossSize: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color(nsColor: RGBColor.defaultBackground).opacity(isDragged ? 0.9 : 0.72))
            .overlay { RoundedRectangle(cornerRadius: 6).fill(.tint.opacity(isHovered && !isDragged ? 0.2 : 0.08)) }
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint.opacity(isHovered ? 1 : 0.5)) }
            .overlay {
                Text(module.title)
                    .font(.callout)
                    .bold()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 6)
                    .opacity(isDragged ? 0.4 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if module.canBeHidden {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .frame(width: 16, height: 16)
                        .background(Color(nsColor: RGBColor.defaultBackground), in: .circle)
                        .overlay { Circle().strokeBorder(.tertiary) }
                        .frame(width: Self.crossSize, height: Self.crossSize)
                }
            }
            // A view of its own over it all: the clicks would go through SwiftUI's to the controls under it.
            .overlay { SamplerModuleGrip(canBeHidden: module.canBeHidden, dragged: dragged, dropped: dropped, hide: hide, hovered: { isHovered = $0 }) }
            .help(module.canBeHidden ? "Drag it to an edge of another module to put it there, or onto its middle to swap them. The cross hides it: “Add” brings it back." : "Drag it to an edge of another module to put it there, or onto its middle to swap them.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(module.title)
            .accessibilityActions { if module.canBeHidden { Button("Hide", action: hide) } }
    }
}
