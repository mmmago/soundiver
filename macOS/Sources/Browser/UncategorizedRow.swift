import SwiftUI

/// The local sounds without a category, under the categories. It isn't one: it can't be renamed or deleted.
struct UncategorizedRow: View {
    let count: Int
    let database: Int64?

    var body: some View {
        Label {
            Text("Uncategorized")
        } icon: {
            SidebarIcon(systemName: "questionmark.folder")
        }
        .lineLimit(1)
        .badge(count)
        .tag(LibraryScope.uncategorized(database: database))
        .modifier(SidebarRowStyle())
    }
}
