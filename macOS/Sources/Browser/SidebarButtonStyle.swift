import SwiftUI

/// The buttons at the bottom of the sidebar: only their symbol and title, as readable as the rows above. macOS's borderless buttons are gray: they looked disabled.
struct SidebarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SidebarButtonLabel(label: configuration.label, isPressed: configuration.isPressed)
    }
}

/// Reads whether the button is enabled, which a `ButtonStyle` itself can't.
private struct SidebarButtonLabel<Label: View>: View {
    let label: Label
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .foregroundStyle(.primary)
            .contentShape(.rect)
            .opacity(isEnabled ? isPressed ? 0.6 : 1 : 0.4)
    }
}
