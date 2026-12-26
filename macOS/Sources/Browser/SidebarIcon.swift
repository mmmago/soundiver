import SwiftUI

/// An SF Symbol for a row of the sidebar, fitted in the same box for every row: symbols have very different widths, and the wide ones touch the arrow and the name.
struct SidebarIcon: View {
    let systemName: String

    private static let box = CGSize(width: 18, height: 16)

    var body: some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .frame(width: Self.box.width, height: Self.box.height)
            // The row's text says it all.
            .accessibilityHidden(true)
    }
}
