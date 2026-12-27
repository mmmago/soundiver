import SwiftUI

struct FolderLabel: View {
    let model: AppModel
    let folder: SoundFolder
    @State private var isExcluding = false

    var body: some View {
        Label {
            Text(folder.name)
        } icon: {
            SidebarIcon(systemName: "folder")
        }
        .lineLimit(1)
        .tag(LibraryScope.folder(database: folder.databaseID, path: folder.path))
        .modifier(SidebarRowStyle())
        .contextMenu {
            Button("Show in Finder", action: reveal).disabled(url == nil)
            Divider()
            Button("Exclude from Database…") { isExcluding = true }
        }
        .confirmationDialog("Leave “\(folder.name)” out of the database?", isPresented: $isExcluding) {
            Button("Exclude Folder", role: .destructive) { model.exclude(folder) }
        } message: {
            Text("Its sounds, and those of its folders, are taken out of Soundiver, with their marks, their categories and the descriptions you edited. They stay on the disk. “Excluded Folders…”, in the database's menu, brings the folder back.")
        }
    }

    /// Nil while its disk isn't connected.
    private var url: URL? {
        guard let database = model.databases.first(where: { $0.id == folder.databaseID }), database.isConnected else { return nil }
        return URL(filePath: LibraryStore.join(database.root, folder.path))
    }

    private func reveal() {
        if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}
