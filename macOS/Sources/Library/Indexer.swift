import Foundation

/// Reads a folder or disk into the library. Files that didn't change since the last time are left alone.
enum Indexer {
    /// Folders that are documents or apps: their content isn't a sound library.
    static let packages: Set<String> = ["app", "logicx", "band", "bundle", "component", "vst", "vst3", "aaxplugin", "framework",
                                                "photoslibrary", "musiclibrary", "tvlibrary", "fcpbundle", "imovielibrary", "sparsebundle"]

    /// Those that can be a database: folders and disks, not documents nor apps.
    static func folders(among urls: [URL]) -> [URL] {
        urls.filter { url in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isFolder) && isFolder.boolValue
                && !packages.contains(url.pathExtension.lowercased())
        }
    }

    /// Returns the sounds that weren't in the library before. When the last scan didn't go all the way through, they are all of the
    /// database's: those it had time to add were never told.
    @discardableResult
    @concurrent static func scan(_ database: SoundDatabase, in store: LibraryStore, progress: @Sendable (Int, Int) async -> Void) async throws -> [Int64] {
        var walk = try walk(database.root)
        if !database.excluded.isEmpty { walk.files.removeAll { database.excluded.contains($0.path) } }
        let known = try store.knownFiles(in: database.id)
        let changed = walk.files.filter { file in
            guard let old = known[file.path] else { return true }
            return old.size != file.size || old.modified != file.modified
        }
        await progress(0, changed.count)
        var done = 0
        var added: [Int64] = []
        for start in stride(from: 0, to: changed.count, by: 200) {
            try Task.checkCancellation()
            let batch = changed[start..<min(start + 200, changed.count)]
            let scanned = await withTaskGroup(of: LibraryStore.ScannedFile.self) { group in
                var results: [LibraryStore.ScannedFile] = []
                var pending = batch.makeIterator()
                func addNext() {
                    guard let file = pending.next() else { return }
                    group.addTask {
                        // A file that can't be read is still listed, without its details.
                        let metadata = (try? AudioMetadata.read(URL(filePath: LibraryStore.join(database.root, file.path)))) ?? AudioMetadata()
                        return .init(path: file.path, size: file.size, modified: file.modified, metadata: metadata)
                    }
                }
                for _ in 0..<6 { addNext() }
                while let result = await group.next() {
                    results.append(result)
                    addNext()
                }
                return results
            }
            // Unplugged halfway: what failed to read isn't worth keeping.
            guard database.isReachable else { throw CocoaError(.fileReadNoSuchFile) }
            let ids = try store.save(scanned, in: database.id)
            added += zip(scanned, ids).filter { known[$0.0.path] == nil }.map(\.1)
            done += batch.count
            await progress(done, changed.count)
        }
        // After an incomplete walk, a file that wasn't seen may well still be there.
        let seen = Set(walk.files.lazy.map(\.path))
        let missing = walk.isComplete ? known.filter { !seen.contains($0.key) }.map(\.value.id) : []
        try store.finishScan(of: database.id, removing: missing)
        guard database.indexed == nil, !added.isEmpty else { return added }
        return try await store.search("", in: .database(database.id), sort: .name, ascending: true)
    }

    /// Reads the library named in the metadata of the files scanned before it was kept (library version 10), without anything else:
    /// their waveforms stay. Returns whether some sound has one.
    @concurrent static func readLibraries(of database: SoundDatabase, in store: LibraryStore) async throws -> Bool {
        var found = false
        while true {
            try Task.checkCancellation()
            let batch = try store.filesWithoutLibrary(in: database.id, limit: 200)
            guard !batch.isEmpty, database.isReachable else { return found }
            let read = await withTaskGroup(of: (id: Int64, library: String).self) { group in
                var results: [(id: Int64, library: String)] = []
                var pending = batch.makeIterator()
                func addNext() {
                    guard let file = pending.next() else { return }
                    group.addTask { (file.id, (try? AudioMetadata.read(URL(filePath: file.path)))?.library ?? "") }
                }
                for _ in 0..<6 { addNext() }
                while let result = await group.next() {
                    results.append(result)
                    addNext()
                }
                return results
            }
            // Unplugged halfway: they're read when the disk is back.
            guard database.isReachable else { return found }
            try store.setLibraries(read)
            if read.contains(where: { !$0.library.isEmpty }) { found = true }
        }
    }
}
