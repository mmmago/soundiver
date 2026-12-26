import SwiftUI

/// A row of the sidebar with an arrow that opens its subfolders. They are read from the library when it is opened.
struct FolderDisclosure<RowLabel: View>: View {
    let model: AppModel
    let database: Int64
    let path: String
    @ViewBuilder let label: RowLabel
    @State private var isExpanded = false
    @State private var folders: [SoundFolder] = []

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(folders) { FolderRow(model: model, folder: $0) }
        } label: {
            // Not on the ForEach: while it is empty it has no row, and the changes would never be seen.
            label
                .onChange(of: isExpanded, load)
                .onChange(of: model.treeVersion, load)
        }
    }

    private func load() {
        if isExpanded { folders = model.subfolders(database: database, path: path) }
    }
}
