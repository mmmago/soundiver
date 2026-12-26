import Foundation

/// The plug-in doesn't read the library: only where it is, for what the app keeps next to it (presets, list of the effects).
enum LibraryStore {
    static let defaultLocation = AppIdentity.supportFolder.appending(path: "Library.sqlite")
}
