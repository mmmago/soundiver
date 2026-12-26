import SwiftUI

/// Behind a row of the sidebar: the custom accent color when the row is selected and the sidebar has the focus, where macOS only draws its own accent color.
struct SidebarRowBackground: View {
    /// Marks the row even when it isn't the selected one.
    var isActiveSource = false
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.customAccentColor) private var accentColor

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(fill)
            .padding(.horizontal, 10)
    }

    private var fill: AnyShapeStyle {
        if prominence == .increased, let accentColor { return AnyShapeStyle(accentColor.color) }
        return isActiveSource ? AnyShapeStyle(.quinary) : AnyShapeStyle(.clear)
    }
}
