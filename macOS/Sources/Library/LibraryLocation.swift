import Foundation

/// The folder of the library file: the app's, or the one chosen in Settings, "Database". The file is only moved as the app opens, when nothing reads it.
struct LibraryLocation {
    struct Problem: LocalizedError { let errorDescription: String? }

    static let fileName = "Library.sqlite"
    private static let folderKey = "libraryFolder"
    /// The folder chosen for the next launch, and whether the library goes there (or else one that is already there is opened).
    private static let nextKey = "nextLibraryFolder", movesKey = "movesLibrary"

    var defaults = UserDefaults.standard
    var standardFolder = AppIdentity.supportFolder
    var discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    var folder: URL { defaults.string(forKey: Self.folderKey).map { URL(filePath: $0, directoryHint: .isDirectory) } ?? standardFolder }
    var file: URL { folder.appending(path: Self.fileName) }
    var isStandard: Bool { isSame(folder, standardFolder) }

    /// Whether another library is already there.
    func hasLibrary(in folder: URL) -> Bool { !isSame(folder, self.folder) && exists(folder.appending(path: Self.fileName)) }

    /// Refuses a folder where SQLite can't work: read-only, or on some network disks.
    func checkCanHold(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let trial = folder.appending(path: ".Soundiver-\(UUID().uuidString).sqlite")
        defer { Self.files(of: trial).forEach { try? FileManager.default.removeItem(at: $0) } }
        do {
            let database = try SQLite(path: trial.path(percentEncoded: false))
            try database.script("CREATE TABLE trial(id INTEGER)")
        } catch {
            throw Problem(errorDescription: "The library can't be in “\(folder.lastPathComponent)”: its disk doesn't let Soundiver write there as it needs to.")
        }
    }

    /// From the next launch. `moving`: with the library in use, or else to use the one that is already there.
    func choose(_ folder: URL, moving: Bool) {
        defaults.set(folder.path(percentEncoded: false), forKey: Self.nextKey)
        defaults.set(moving, forKey: Self.movesKey)
    }

    /// Goes to the folder that was chosen. The library stays where it was when it can't: what is returned says why.
    func finishMove() -> String? {
        guard let path = defaults.string(forKey: Self.nextKey) else { return nil }
        let next = URL(filePath: path, directoryHint: .isDirectory), moves = defaults.bool(forKey: Self.movesKey)
        defaults.removeObject(forKey: Self.nextKey)
        defaults.removeObject(forKey: Self.movesKey)
        guard !isSame(next, folder) else { return nil }
        let former = file
        do {
            if moves, exists(former) { try copy(former, to: next) }
        } catch {
            return "The library couldn't be moved to “\(next.lastPathComponent)”, and stays where it was. \(error.localizedDescription)"
        }
        if isSame(next, standardFolder) { defaults.removeObject(forKey: Self.folderKey) } else { defaults.set(path, forKey: Self.folderKey) }
        // Its copy is in use from now on: one that can't go to the Trash is only left there.
        if moves, (try? discard(former)) != nil { Self.files(of: former).dropFirst().forEach { try? FileManager.default.removeItem(at: $0) } }
        return nil
    }

    /// A library that isn't there any more must not be replaced by an empty one without a word: its disk may only be away.
    func check() throws {
        guard !isStandard, !exists(file) else { return }
        throw Problem(errorDescription: "It should be in \((folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath). If it's on a disk that isn't connected, connect it and try again.")
    }

    /// Back to the app's folder, where an empty library is made when there is none.
    func useStandard() { defaults.removeObject(forKey: Self.folderKey) }

    private func copy(_ file: URL, to folder: URL) throws {
        let new = folder.appending(path: Self.fileName), partial = folder.appending(path: Self.fileName + ".partial")
        guard !exists(new) else { throw Problem(errorDescription: "There is already a library in this folder.") }
        try gather(file)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: partial)
        do {
            try FileManager.default.copyItem(at: file, to: partial)
            try FileManager.default.moveItem(at: partial, to: new)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }

    /// Puts the last changes, which are beside the library, in the file itself. SQLite only leaves that mode, and says so, when nothing else has it open.
    private func gather(_ file: URL) throws {
        let database = try SQLite(path: file.path(percentEncoded: false))
        guard try database.query("PRAGMA journal_mode=DELETE", [], { $0.text(0) }) == ["delete"] else { throw Problem(errorDescription: "Another app is using it.") }
    }

    /// With what SQLite puts beside it, and macOS's leaves there once it's closed.
    static func files(of library: URL) -> [URL] { ["", "-wal", "-shm"].map { library.deletingLastPathComponent().appending(path: library.lastPathComponent + $0) } }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    private func isSame(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.path() == b.standardizedFileURL.path() }
}
