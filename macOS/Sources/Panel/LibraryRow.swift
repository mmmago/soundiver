import SwiftUI

/// A manufacturer or a library in the panel's "Libraries", with its number of sounds.
struct LibraryRow: View {
    let node: LibraryNode

    var body: some View {
        Text(node.name)
            .lineLimit(1)
            .help(node.name)
            .badge(node.count)
            .tag(node.filter)
            .modifier(SidebarRowStyle())
    }
}
