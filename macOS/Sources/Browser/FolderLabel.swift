import SwiftUI

struct FolderLabel: View {
    let model: AppModel
    let folder: SoundFolder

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
            // All those selected, when it's one of them.
            let folders = model.foldersActedOn(from: folder)
            Button(folders.count == 1 ? "Exclude from Database…" : "Exclude \(folders.count) Folders from Database…") { model.askToExclude(folders) }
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
