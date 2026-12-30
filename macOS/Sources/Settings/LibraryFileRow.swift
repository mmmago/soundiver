import SwiftUI

/// Where the library file is. Another folder is only used once the app has opened again.
struct LibraryFileRow: View {
    let library: URL
    @State private var chosen: URL?
    @State private var isConfirmingMove = false
    @State private var isConfirmingOther = false
    @State private var problem: String?
    @State private var isShowingProblem = false

    private let location = LibraryLocation()
    /// Opened with `-libraryPath`: that one stays.
    private var isCustom: Bool { LibraryStore.customLocation != nil }

    var body: some View {
        LabeledContent {
            HStack {
                if !isCustom, !location.isStandard { Button("Reset") { choose(location.standardFolder) } }
                Button("Move…", action: chooseFolder)
                    .disabled(isCustom)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([library]) }
            }
        } label: {
            Text("Library file")
            Text((library.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                .textSelection(.enabled)
        }
        .alert("Move the library to “\(chosen?.lastPathComponent ?? "")”?", isPresented: $isConfirmingMove) {
            Button("Move and Relaunch") { relaunch(moving: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Soundiver closes and opens again to move it. What is in the sampler is lost. The disk of this folder has to be connected each time that Soundiver is opened.")
        }
        .background {
            Color.clear
                .alert("There is already a library in “\(chosen?.lastPathComponent ?? "")”", isPresented: $isConfirmingOther) {
                    Button("Use It and Relaunch") { relaunch(moving: false) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Soundiver closes and opens again with that one. What is in the sampler is lost. The library in use now stays where it is, unchanged.")
                }
        }
        .background {
            Color.clear
                .alert("The library stays where it is", isPresented: $isShowingProblem) {
                    Button("OK") {}
                } message: {
                    Text(problem ?? "")
                }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = library.deletingLastPathComponent()
        panel.prompt = "Choose"
        panel.message = "Choose the folder of the library: on a disk that is always connected, and not one that a cloud service synchronizes."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        choose(url)
    }

    private func choose(_ folder: URL) {
        guard folder.standardizedFileURL.path() != location.folder.standardizedFileURL.path() else { return }
        do {
            try location.checkCanHold(folder)
            chosen = folder
            if location.hasLibrary(in: folder) { isConfirmingOther = true } else { isConfirmingMove = true }
        } catch { say(error) }
    }

    private func relaunch(moving: Bool) {
        guard let chosen else { return }
        do {
            try AppReopener.reopen()
            location.choose(chosen, moving: moving)
            // With an alert still open, macOS doesn't let an app quit.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                NSApp.terminate(nil)
            }
        } catch { say(error) }
    }

    private func say(_ error: any Error) {
        problem = error.localizedDescription
        isShowingProblem = true
    }
}
