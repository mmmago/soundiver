import Foundation
import SoundiverKit

/// Where Live keeps its things.
extension LiveRemoteScript {
    /// One folder per version: "Live 12.1".
    static var preferences: URL { URL.roamingDirectory.appending(path: "Ableton") }
    static func preferences(of version: String) -> URL { preferences.appending(path: version).appending(path: "Preferences") }
    /// Where Live puts the User Library until it's moved.
    static var firstUserLibrary: URL { URL.documentsDirectory.appending(path: "Ableton/User Library", directoryHint: .isDirectory) }
}
