import Foundation

/// A tab of the file list: what it shows and has selected, kept while another tab is in front (`AppModel.tabs`).
/// The tab in front keeps its own in `AppModel` itself; this is only brought up to date when another one is chosen.
struct BrowserTab: Identifiable {
    let id = UUID()
    var scope: LibraryScope = .all
    var localBrowseMode = LocalBrowseMode.files
    var searchText = ""
    var transcriptText = ""
    /// The library chosen in the panel.
    var library: LibraryFilter?
    var selectedIDs: [Int64] = []
    /// The sound shown: the last row that was clicked.
    var file: SoundFile?
    /// Where the list was scrolled. nil for a new tab: its top.
    var scroll: ListScrollPosition?
    /// Its list, shown at once when it comes back. nil for a new tab.
    var results: TabResults?
    /// What was done to its sound. nil without one.
    var sound: TabSound?
    /// Its chain of effects, the plugins themselves, with their settings and windows: out of the player while another tab is in front.
    var effects: [EffectSlot] = []

    /// Named after what is searched in it, or "New tab".
    static func title(searching text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "New tab" : text
    }
}
