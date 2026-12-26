import Foundation

/// Soundiver's native extension for REAPER (`reaper_soundiver.dylib`), copied into REAPER's UserPlugins folder.
/// REAPER loads every `reaper_*.dylib` there on launch; it answers `ReaperClient` on 127.0.0.1 only.
enum ReaperPlugin {
    /// Raised when the extension changes: an older one, still running in REAPER, asks for a restart.
    static let version = 1
    static let port = 31418
    static let filename = "reaper_soundiver.dylib"

    static var folder: URL {
        URL.homeDirectory.appending(path: "Library/Application Support/REAPER/UserPlugins", directoryHint: .isDirectory)
    }

    static var destination: URL { folder.appending(path: filename) }

    /// Copies the bundled dylib into REAPER's UserPlugins folder, unless the exact same file is already there.
    /// Replaces via a sibling temporary file so an already-loaded dylib in a running REAPER isn't overwritten in place.
    /// Returns whether a new file was written: REAPER only loads extensions when it starts.
    @discardableResult
    static func install(to targetFolder: URL = folder) throws -> Bool {
        guard let bundled = Bundle.main.url(forResource: "reaper_soundiver", withExtension: "dylib") else {
            throw ReaperError.refused("Soundiver's REAPER extension is missing from the app bundle")
        }
        let source = try Data(contentsOf: bundled)
        let target = targetFolder.appending(path: filename)
        if (try? Data(contentsOf: target)) == source { return false }

        try FileManager.default.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        let staging = targetFolder.appending(path: ".\(filename).\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: bundled, to: staging)
            if FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: target)
            }
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        return true
    }
}
