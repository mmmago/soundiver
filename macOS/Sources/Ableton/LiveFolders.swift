import Foundation

/// Where Live keeps its things.
extension LiveRemoteScript {
    /// One folder per version: "Live 12.1".
    static var preferences: URL { URL.homeDirectory.appending(path: "Library/Preferences/Ableton") }
    static func preferences(of version: String) -> URL { preferences.appending(path: version) }
    /// Where Live puts the User Library until it's moved.
    static var firstUserLibrary: URL { URL.homeDirectory.appending(path: "Music/Ableton/User Library", directoryHint: .isDirectory) }
}
