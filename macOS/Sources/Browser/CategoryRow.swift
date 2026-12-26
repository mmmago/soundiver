import SwiftUI

/// A local category in the sidebar.
struct CategoryRow: View {
    let model: AppModel
    let category: SoundCategory
    /// The database whose sounds it shows, or nil for all of them.
    let database: Int64?
    @State private var isRenaming = false
    @State private var isRemoving = false
    @State private var newName = ""

    var body: some View {
        Label {
            Text(category.name)
        } icon: {
            SidebarIcon(systemName: category.symbolName)
        }
        .lineLimit(1)
        .badge(category.fileCount)
        .tag(LibraryScope.localCategory(category.id, database: database))
        .modifier(SidebarRowStyle())
        .contextMenu {
            Button("Rename…", action: startRenaming)
            Divider()
            Button("Delete…", role: .destructive) { isRemoving = true }
        }
        .alert("Rename Category", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Rename", action: rename)
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(category.name)”?", isPresented: $isRemoving) {
            Button("Delete Category", role: .destructive, action: remove)
        } message: {
            Text("The category is removed from Soundiver. Your audio files stay untouched on disk.")
        }
    }

    private func startRenaming() {
        newName = category.name
        isRenaming = true
    }

    private func rename() { model.renameCategory(category, to: newName) }
    private func remove() { model.removeCategory(category) }
}
