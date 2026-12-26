import SwiftUI

/// Behind a bar of the main window: the window's background, so that the bars are part of it.
struct BarBackground: ViewModifier {
    @Environment(\.windowBackground) private var background

    func body(content: Content) -> some View {
        content.background(background)
    }
}
