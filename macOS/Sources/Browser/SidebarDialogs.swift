import SwiftUI

/// The dialogs of the databases and folders, once for the whole sidebar. On a row, they'd be on each of the rows under it too: the same one opened
/// again and again, and went away with a row that a scan changes.
struct SidebarDialogs: View {
    @Bindable var model: AppModel
    @State private var newName = ""
    /// "Don't warn me again" of the dialog shown: only kept once what it asks is confirmed.
    @State private var isLast = false

    var body: some View {
        ZStack {
            Color.clear
                .confirmationDialog(excludingTitle, isPresented: isShown { if case .excluding = $0 { true } else { false } }) {
                    Button(excluded.count == 1 ? "Exclude Folder" : "Exclude \(excluded.count) Folders", role: .destructive) { [excluded] in
                        confirmed { model.asksBeforeExcluding = false }
                        model.exclude(excluded)
                    }
                } message: {
                    Text(excluded.count == 1
                         ? "Its sounds, and those of its folders, are taken out of Soundiver, with their marks, their categories and the descriptions you edited. They stay on the disk. “Excluded Folders…”, in the database's menu, brings the folder back."
                         : "Their sounds, and those of their folders, are taken out of Soundiver, with their marks, their categories and the descriptions you edited. They stay on the disk. “Excluded Folders…”, in the database's menu, brings the folders back.")
                }
                .dialogSuppressionToggle("Don't warn me again", isSuppressed: $isLast)
            Color.clear
                .confirmationDialog("Remove “\(database?.name ?? "")”?", isPresented: isShown { if case .removing = $0 { true } else { false } }, presenting: database) { database in
                    Button("Remove Database", role: .destructive) {
                        confirmed { model.asksBeforeRemoving = false }
                        model.remove(database)
                    }
                } message: { _ in
                    Text("Its index is deleted, with the marks and the descriptions you edited. The sounds stay on the disk.")
                }
                .dialogSuppressionToggle("Don't warn me again", isSuppressed: $isLast)
            Color.clear
                .confirmationDialog("Remove the transcripts of “\(database?.name ?? "")”?", isPresented: isShown { if case .removingTranscripts = $0 { true } else { false } }, presenting: database) { database in
                    Button("Remove Transcripts", role: .destructive) { model.removeTranscripts(of: database) }
                } message: { _ in
                    Text("It can then be transcribed again, in another language for instance, from the start.")
                }
            Color.clear
                .alert("Rename Database", isPresented: isShown { if case .renaming = $0 { true } else { false } }, presenting: database) { database in
                    TextField("Name", text: $newName)
                    Button("Rename") { model.rename(database, to: newName) }
                    Button("Cancel", role: .cancel) {}
                }
            Color.clear
                .sheet(isPresented: isShown { if case .excludedFolders = $0 { true } else { false } }) {
                    // As it is now, not as it was when the sheet opened: it's read again for each folder brought back.
                    if case .excludedFolders(let id) = model.sidebarDialog, let database = model.databases.first(where: { $0.id == id }) {
                        ExcludedFoldersSheet(model: model, database: database)
                    }
                }
        }
        .accessibilityHidden(true)
        .onChange(of: model.isShowingSidebarDialog) {
            guard model.isShowingSidebarDialog else { return }
            isLast = false
            if case .renaming(let database) = model.sidebarDialog { newName = database.name }
        }
    }

    private func isShown(_ isIt: @escaping (SidebarDialog) -> Bool) -> Binding<Bool> {
        Binding { model.isShowingSidebarDialog && model.sidebarDialog.map(isIt) == true } set: { model.isShowingSidebarDialog = $0 }
    }

    /// The checkbox may only be told after the button.
    private func confirmed(_ stopAsking: @escaping () -> Void) {
        Task { if isLast { stopAsking() } }
    }

    private var excluded: [LibraryFilter] {
        if case .excluding(let folders) = model.sidebarDialog { folders } else { [] }
    }

    private var excludingTitle: String {
        excluded.count == 1 ? "Leave “\(excluded[0].name)” out of the database?" : "Leave \(excluded.count) folders out of the database?"
    }

    private var database: SoundDatabase? {
        switch model.sidebarDialog {
        case .renaming(let database), .removing(let database), .removingTranscripts(let database): database
        case .excluding, .excludedFolders, nil: nil
        }
    }
}
