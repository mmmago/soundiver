import SwiftUI

/// In Spot Settings: where the files made for the DAWs are, how long they're kept and how much room they take.
struct SpottedFilesSection: View {
    let target: SpotTarget
    let keeper: SpottedFilesKeeper
    @State private var isConfirmingUnkept = false
    @State private var newLimit: Int64 = 0
    @State private var isConfirmingLimit = false

    var body: some View {
        Section("Spotted files") {
            if target.usesSpottedFiles {
                Toggle(isOn: Binding { keeper.keeps(target) } set: { keeps in
                    if keeps { keeper.setKeeps(true, for: target) } else { isConfirmingUnkept = true }
                }) {
                    Text("Keep the files sent to \(target.title)")
                    Text("\(target.title) plays them where they are. Otherwise, they go to the Trash once \(target.title) is closed.")
                }
                .alert("Don't keep the files sent to \(target.title)?", isPresented: $isConfirmingUnkept) {
                    Button("Don't Keep", role: .destructive) { keeper.setKeeps(false, for: target) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Those sent from now on go to the Trash once \(target.title) is closed. Their clips then go offline, unless the session has its own copy of them. \(target.copyAdvice)")
                }
            } else {
                LabeledContent {
                } label: {
                    Text("Nothing to keep for \(target.title)")
                    Text("It copies what it's sent into the session's “Audio Files”. The folder below is for the other apps.")
                }
            }
            LabeledContent {
                HStack {
                    if !keeper.isFolderStandard { Button("Reset") { keeper.choose(nil) } }
                    Button("Choose…", action: chooseFolder)
                    Button("Show in Finder", action: showFolder)
                }
            } label: {
                Text("Folder")
                Text(folderText)
            }
            LabeledContent {
                MenuPicker("Maximum size", selection: Binding { keeper.limit } set: { choose($0) }, value: title(of: keeper.limit)) {
                    Text(title(of: 0)).tag(Int64(0))
                    ForEach(SpottedFilesKeeper.limits, id: \.self) { Text(title(of: $0)).tag($0) }
                }
            } label: {
                Text("Maximum size")
                Text("Over it, the oldest files that Soundiver put in this folder go to the Trash, which has to be emptied to free the disk. The clips that still use them go offline.")
            }
            .alert("Limit the spotted files to \(title(of: newLimit))?", isPresented: $isConfirmingLimit) {
                Button("Limit", role: .destructive) { keeper.setLimit(newLimit) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(limitWarning)
            }
        }
        .onAppear(perform: keeper.updateUsage)
    }

    private var folderText: String {
        let path = (keeper.folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
        let files = keeper.usage.count == 1 ? "1 file" : "\(keeper.usage.count.formatted()) files"
        return "\(path)\n\(files), \(keeper.usage.size.formatted(.byteCount(style: .file)))"
    }

    private var limitWarning: String {
        let excess = keeper.excess(over: newLimit)
        let now = excess.count == 0 ? "" : " \(excess.count == 1 ? "1 file goes" : "\(excess.count.formatted()) files go") there now (\(excess.size.formatted(.byteCount(style: .file))))."
        return "Over it, the oldest ones go to the Trash.\(now) The clips that use them go offline, in every session that doesn't have its own copy of them."
    }

    private func title(of limit: Int64) -> String { limit == 0 ? "No limit" : "\(limit / SpottedFilesKeeper.gigabyte) GB" }

    /// Only a lower limit can take files out.
    private func choose(_ limit: Int64) {
        guard limit != keeper.limit else { return }
        if limit == 0 || keeper.limit != 0 && limit > keeper.limit { return keeper.setLimit(limit) }
        newLimit = limit
        isConfirmingLimit = true
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = keeper.folder
        panel.prompt = "Choose"
        panel.message = "Choose where the files sent to the DAWs are put. Those already sent stay where they are."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        keeper.choose(url)
    }

    private func showFolder() {
        try? FileManager.default.createDirectory(at: keeper.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([keeper.folder])
    }
}
