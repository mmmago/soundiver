import Foundation

/// Finds the VST3 bundles of the Mac and what effects they have. A bundle without a moduleinfo.json is read by `PluginScanner`,
/// in a process of its own (`ScannerProcess`), once: what it found is kept with the bundle's date.
enum VST3Scanner {
    struct Entry: Codable, Sendable {
        let modified: Date
        /// nil when the bundle couldn't be read: it crashed, hung or isn't a VST3.
        let classes: [VST3Class]?
    }

    static var cacheLocation: URL {
        LibraryStore.defaultLocation.deletingLastPathComponent().appending(path: "VST3 Plugins.json")
    }

    /// Every .vst3 in the folders, also in their subfolders.
    static func bundles(in folders: [URL] = folders) -> [URL] {
        var found: [URL] = [], left = folders
        // Not with an enumerator: on Windows, one told to skip a bundle that is a file forgets the folders that come after it.
        while let folder = left.popLast() {
            for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [] {
                if url.pathExtension.lowercased() == "vst3" {
                    if isOffered(url) { found.append(url) }
                } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    left.append(url)
                }
            }
        }
        return found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func modified(_ bundle: URL) -> Date {
        (try? bundle.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    static func moduleInfo(of bundle: URL) -> [VST3Class]? {
        (try? Data(contentsOf: bundle.appending(path: "Contents/Resources/moduleinfo.json"))).flatMap(VST3Class.moduleInfo)
    }

    static func loadCache() -> [String: Entry] {
        (try? Data(contentsOf: cacheLocation)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    static func saveCache(_ cache: [String: Entry]) {
        try? FileManager.default.createDirectory(at: cacheLocation.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: cacheLocation, options: .atomic)
    }

    /// Runs the scanner on one bundle. nil when it fails or takes more than `timeout`.
    static func scan(_ bundle: URL, timeout: Duration = .seconds(30)) async -> [VST3Class]? {
        guard let classes = await ScannerProcess.run([bundle.path(percentEncoded: false)], timeout: timeout)?["classes"] as? [[String: String]] else { return nil }
        return classes.map(VST3Class.init(scanned:))
    }
}
