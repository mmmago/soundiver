import SwiftUI

/// In place of the main window's content when the library can't be opened.
struct LibraryProblemView: View {
    let error: any Error
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Can't open the library", systemImage: "exclamationmark.triangle")
        } description: {
            Text(error.localizedDescription)
        } actions: {
            Button("Try Again", action: retry)
            if LibraryStore.customLocation == nil, !LibraryLocation().isStandard {
                Button("Use the Library in Soundiver's Own Folder") {
                    LibraryLocation().useStandard()
                    retry()
                }
                .help("A new one is made when there is none. The other one isn't changed: it can be chosen again in Settings → Database.")
            }
        }
    }
}
