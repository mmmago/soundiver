import Foundation

/// Where the VST3 bundles are.
extension VST3Scanner {
    static var folders: [URL] {
        [URL(filePath: "/Library/Audio/Plug-Ins/VST3"), URL.libraryDirectory.appending(path: "Audio/Plug-Ins/VST3")]
    }

    /// Those that can't be loaded say so once they're chosen.
    static func isOffered(_ bundle: URL) -> Bool { true }
}
