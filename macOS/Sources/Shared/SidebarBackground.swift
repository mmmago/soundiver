import SwiftUI

/// Behind the sidebar's list: the window's background, instead of the translucent sidebar of macOS.
struct SidebarBackground: ViewModifier {
    @Environment(\.windowBackground) private var background

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(background)
    }
}
