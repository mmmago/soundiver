import SwiftUI

/// What changes all the time while a control is dragged, in a place that never changes its size: only it is drawn again, and nothing around it, up to
/// the window, is laid out again (as an overlay, it isn't asked for its size).
struct Steady<Content: View>: View {
    var width: CGFloat?
    var height: CGFloat?
    var alignment = Alignment.center
    @ViewBuilder let content: Content

    var body: some View {
        Color.clear
            .frame(width: width, height: height)
            .overlay(alignment: alignment) { content }
    }
}
