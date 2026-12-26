import SwiftUI

struct FolderRow: View {
    let model: AppModel
    let folder: SoundFolder

    var body: some View {
        if folder.hasChildren {
            FolderDisclosure(model: model, database: folder.databaseID, path: folder.path) {
                FolderLabel(model: model, folder: folder)
            }
        } else {
            FolderLabel(model: model, folder: folder)
        }
    }
}
