import SwiftUI

/// The colors of a row of the sidebar: its icon and its highlight follow the custom accent color. For every row that can be selected.
struct SidebarRowStyle: ViewModifier {
    /// Keeps "Local sounds" marked while the selection is one of its databases, folders or categories.
    var isActiveSource = false
    @Environment(\.customAccentColor) private var accentColor

    func body(content: Content) -> some View {
        content
            // Only works on the rows, not on the whole list.
            .listItemTint(accentColor.map { .fixed($0.color) })
            .listRowBackground(SidebarRowBackground(isActiveSource: isActiveSource))
            .accessibilityAddTraits(isActiveSource ? .isSelected : [])
    }
}
