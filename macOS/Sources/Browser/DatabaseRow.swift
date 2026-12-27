import SwiftUI

/// A database in the sidebar, with its folders underneath. What its menu asks is in `SidebarDialogs`.
struct DatabaseRow: View {
    let model: AppModel
    let database: SoundDatabase

    var body: some View {
        FolderDisclosure(model: model, database: database.id, path: "") {
            DatabaseLabel(database: database, progress: model.scans[database.id], transcribed: model.databaseTranscription.progress[database.id])
                .tag(LibraryScope.database(database.id))
                .modifier(SidebarRowStyle())
                .contextMenu {
                    Button("Update", action: update).disabled(!database.isConnected || model.scans[database.id] != nil)
                    Button("Rename…") { model.show(.renaming(database)) }
                    Button("Show in Finder", action: reveal).disabled(!database.isConnected)
                    if !database.excluded.isEmpty {
                        Button("Excluded Folders…") { model.show(.excludedFolders(database: database.id)) }
                    }
                    Divider()
                    if model.databaseTranscription.progress[database.id] != nil {
                        Button("Stop Transcribing") { model.stopTranscription(of: database) }
                    } else if database.transcription != .done {
                        Button("Transcribe…") { model.askToTranscribe(database) }.disabled(!database.isConnected)
                    }
                    if database.transcription != .none {
                        Button("Remove Transcripts…") { model.show(.removingTranscripts(database)) }
                    }
                    Divider()
                    Button("Remove…", role: .destructive) { model.askToRemove(database) }
                }
        }
    }

    private func update() { model.scan(database.id) }
    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: database.root)]) }
}
