import Foundation
import SoundiverKit

/// Soundiver's native extension for REAPER, copied into REAPER's UserPlugins folder.
/// REAPER loads every `reaper_*.dll` there on launch; it answers `ReaperClient` on 127.0.0.1 only.
enum ReaperPlugin {
    /// Raised when the extension changes: an older one, still running in REAPER, asks for a restart.
    static let version = 1
    static let port = 31418
    /// Made for Intel only: REAPER for ARM takes those too.
    static let filename = "reaper_soundiver-x64.dll"

    static var folder: URL { URL.roamingDirectory.appending(path: "REAPER/UserPlugins", directoryHint: .isDirectory) }
    static var destination: URL { folder.appending(path: filename) }

    /// Copies the extension into REAPER's UserPlugins folder, unless the exact same file is already there.
    /// Returns whether a new file was written: REAPER only loads extensions when it starts.
    @discardableResult
    static func install(to targetFolder: URL = folder) throws -> Bool {
        guard let bundled = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "Extensions/\(filename)"), let source = try? Data(contentsOf: bundled) else {
            throw ReaperError.refused("Soundiver's REAPER extension is missing from the app's folder")
        }
        let files = FileManager.default
        let target = targetFolder.appending(path: filename)
        if (try? Data(contentsOf: target)) == source { return false }

        try files.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        // Windows doesn't let go of one that REAPER has loaded, but it can have another name: it's taken away the next time. Not "reaper_…", or REAPER would load both.
        let former = (try? files.contentsOfDirectory(at: targetFolder, includingPropertiesForKeys: nil)) ?? []
        for file in former where file.lastPathComponent.hasPrefix("soundiver-former-") { try? files.removeItem(at: file) }
        let staging = targetFolder.appending(path: "soundiver-former-\(UUID().uuidString)")
        if files.fileExists(atPath: target.shownPath) { try files.moveItem(at: target, to: staging) }
        do { try source.write(to: target) } catch {
            try? files.removeItem(at: target)
            try? files.moveItem(at: staging, to: target)
            throw error
        }
        try? files.removeItem(at: staging)
        return true
    }
}
