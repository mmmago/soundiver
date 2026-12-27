import SwiftUI

/// Laid over the sidebar: takes the folders and disks dropped anywhere on it (`FolderDropNSView`).
struct FolderDropArea: NSViewRepresentable {
    /// false when there is no folder among them.
    let take: ([URL]) -> Bool
    @Environment(\.customAccentColor) private var accentColor

    func makeNSView(context: Context) -> FolderDropNSView { FolderDropNSView() }

    func updateNSView(_ view: FolderDropNSView, context: Context) {
        view.take = take
        view.color = accentColor?.nsColor ?? .controlAccentColor
    }
}
