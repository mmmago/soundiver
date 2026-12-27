/// The folders of a database that are left out of it, with all that is under them: relative to its root, as `SoundFolder.path`.
struct ExcludedFolders: Hashable, Sendable {
    let paths: [String]

    init(_ paths: [String] = []) { self.paths = paths }

    var isEmpty: Bool { paths.isEmpty }

    /// Whether this file or folder is one of them, or under one.
    func contains(_ path: String) -> Bool {
        paths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}
