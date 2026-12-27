import SwiftUI

/// A database in the sidebar, with its folders underneath.
struct DatabaseRow: View {
    let model: AppModel
    let database: SoundDatabase
    @State private var isRenaming = false
    @State private var isRemoving = false
    @State private var isRemovingTranscripts = false
    @State private var isShowingExcluded = false
    @State private var newName = ""

    var body: some View {
        FolderDisclosure(model: model, database: database.id, path: "") {
            DatabaseLabel(database: database, progress: model.scans[database.id], transcribed: model.databaseTranscription.progress[database.id])
                .tag(LibraryScope.database(database.id))
                .modifier(SidebarRowStyle())
                .contextMenu {
                    Button("Update", action: update).disabled(!database.isConnected || model.scans[database.id] != nil)
                    Button("Rename…", action: startRenaming)
                    Button("Show in Finder", action: reveal).disabled(!database.isConnected)
                    if !database.excluded.isEmpty {
                        Button("Excluded Folders…") { isShowingExcluded = true }
                    }
                    Divider()
                    if model.databaseTranscription.progress[database.id] != nil {
                        Button("Stop Transcribing") { model.stopTranscription(of: database) }
                    } else if database.transcription != .done {
                        Button("Transcribe…") { model.askToTranscribe(database) }.disabled(!database.isConnected)
                    }
                    if database.transcription != .none {
                        Button("Remove Transcripts…") { isRemovingTranscripts = true }
                    }
                    Divider()
                    Button("Remove…", role: .destructive) { isRemoving = true }
                }
        }
        .alert("Rename Database", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Rename", action: rename)
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $isShowingExcluded) { ExcludedFoldersSheet(model: model, database: database) }
        .confirmationDialog("Remove “\(database.name)”?", isPresented: $isRemoving) {
            Button("Remove Database", role: .destructive, action: remove)
        } message: {
            Text("Its index is deleted, with the marks and the descriptions you edited. The sounds stay on the disk.")
        }
        .confirmationDialog("Remove the transcripts of “\(database.name)”?", isPresented: $isRemovingTranscripts) {
            Button("Remove Transcripts", role: .destructive, action: removeTranscripts)
        } message: {
            Text("It can then be transcribed again, in another language for instance, from the start.")
        }
    }

    private func removeTranscripts() { model.removeTranscripts(of: database) }
    private func update() { model.scan(database.id) }
    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: database.root)]) }
    private func rename() { model.rename(database, to: newName) }
    private func remove() { model.remove(database) }

    private func startRenaming() {
        newName = database.name
        isRenaming = true
    }
}
