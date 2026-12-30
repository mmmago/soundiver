import Foundation

/// The plug-in doesn't read the library: only what the app keeps beside it (presets, list of the effects).
enum LibraryStore {
    static let companionsFolder = AppIdentity.supportFolder
}
