import AppKit
import Observation

/// The files written for the DAWs that play them where they are: in which folder, for how long, and how much room they may take.
/// It only ever takes out those it remembers writing, and puts them in the Trash: a session may still need one.
@MainActor @Observable
final class SpottedFilesKeeper {
    static let gigabyte: Int64 = 1_000_000_000
    static let limits: [Int64] = [1, 2, 5, 10, 20, 50, 100].map { $0 * gigabyte }

    /// How many are in the folder, and their size.
    struct Usage: Equatable, Sendable { var count = 0, size: Int64 = 0 }

    private(set) var usage = Usage()
    /// Where they go. The chosen one, or the standard one while it isn't there.
    private(set) var folder: URL
    /// 0: none.
    private(set) var limit: Int64
    /// The DAWs whose files go to the Trash once they're closed.
    private(set) var unkept: Set<SpotTarget>

    @ObservationIgnored private var files: [SpottedFile] = []
    /// Those of the last spot: never over the limit.
    @ObservationIgnored private var latest: Set<String> = []
    /// Where they're remembered, nil for the tests and on another library: nothing is then read nor saved.
    @ObservationIgnored private let list: URL?
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let standardFolder: URL
    @ObservationIgnored private let isRunning: (SpotTarget) -> Bool
    @ObservationIgnored private let discard: (URL) throws -> Void
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    private static let limitKey = "spottedFilesLimit", unkeptKey = "unkeptSpotTargets"

    init(list: URL?, defaults: UserDefaults?, standardFolder: URL = SpottedFiles.standardFolder,
         isRunning: @escaping (SpotTarget) -> Bool = \.isRunning,
         discard: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.list = list
        self.defaults = defaults
        self.standardFolder = standardFolder
        self.isRunning = isRunning
        self.discard = discard
        folder = SpottedFiles.folder(in: defaults, standard: standardFolder)
        limit = (defaults?.object(forKey: Self.limitKey) as? NSNumber)?.int64Value ?? 0
        unkept = Set((defaults?.stringArray(forKey: Self.unkeptKey) ?? []).compactMap(SpotTarget.init))
        load()
        // Closed while Soundiver was too.
        for target in SpotTarget.allCases { closed(target) }
        updateUsage()
        guard list != nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let identifier = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, let identifier else { return }
                for target in SpotTarget.allCases where target.isApp(identifier) { self.closed(target) }
                self.updateUsage()
            }
        }
    }

    // MARK: Choices

    var isFolderStandard: Bool { folder.standardizedFileURL == standardFolder.standardizedFileURL }

    /// nil: the standard one. Those already written stay where they are: sessions refer to them there.
    func choose(_ url: URL?) {
        defaults?.set(url?.path(percentEncoded: false), forKey: SpottedFiles.folderKey)
        folder = url ?? standardFolder
        updateUsage()
    }

    func keeps(_ target: SpotTarget) -> Bool { !unkept.contains(target) }

    /// Only for those sent from now on. Kept again, those that were still waiting for the DAW to be closed stay too.
    func setKeeps(_ keeps: Bool, for target: SpotTarget) {
        if keeps {
            unkept.remove(target)
            for index in files.indices where files[index].target == target.rawValue { files[index].isTemporary = false }
            save()
        } else {
            unkept.insert(target)
        }
        defaults?.set(unkept.map(\.rawValue).sorted(), forKey: Self.unkeptKey)
    }

    func setLimit(_ limit: Int64) {
        self.limit = limit
        defaults?.set(NSNumber(value: limit), forKey: Self.limitKey)
        keepUnderLimit()
        updateUsage()
    }

    /// What a limit would take out now.
    func excess(over limit: Int64) -> Usage {
        let found = oldest(over: limit)
        return Usage(count: found.count, size: found.reduce(0) { $0 + $1.size })
    }

    // MARK: Files

    /// What was just written for a DAW, also when only some of it could be sent.
    func add(_ urls: [URL], for target: SpotTarget) {
        guard target.usesSpottedFiles else { return }
        let new = urls.compactMap { SpottedFile($0, target: target, isTemporary: !keeps(target)) }
        guard !new.isEmpty else { return }
        let paths = Set(new.map(\.path))
        files.removeAll { paths.contains($0.path) }
        files += new
        latest = paths
        keepUnderLimit()
        save()
        updateUsage()
    }

    /// Those already gone are forgotten, by the user or with another file in their place.
    func updateUsage() {
        var usage = Usage(), gone: Set<String> = []
        for file in files {
            switch file.state {
            case .there(let size):
                guard isInFolder(file) else { continue }
                usage.count += 1
                usage.size += size
            case .gone: gone.insert(file.path)
            case .unreachable: break
            }
        }
        if !gone.isEmpty {
            files.removeAll { gone.contains($0.path) }
            save()
        }
        if usage != self.usage { self.usage = usage }
    }

    private func closed(_ target: SpotTarget) {
        guard files.contains(where: { $0.isTemporary && $0.target == target.rawValue }), !isRunning(target) else { return }
        remove(files.filter { $0.isTemporary && $0.target == target.rawValue })
    }

    private func keepUnderLimit() {
        let old = oldest(over: limit)
        if !old.isEmpty { remove(old.map(\.file)) }
    }

    /// In the folder, the oldest first, as many as it takes.
    private func oldest(over limit: Int64) -> [(file: SpottedFile, size: Int64)] {
        guard limit > 0 else { return [] }
        let there = files.filter(isInFolder).compactMap { file -> (file: SpottedFile, size: Int64)? in
            if case .there(let size) = file.state { (file, size) } else { nil }
        }.sorted { $0.file.date < $1.file.date }
        var excess = there.reduce(0) { $0 + $1.size } - limit
        return there.filter { entry in
            guard excess > 0, !latest.contains(entry.file.path) else { return false }
            excess -= entry.size
            return true
        }
    }

    private func remove(_ old: [SpottedFile]) {
        var removed: Set<String> = []
        for file in old {
            switch file.state {
            // One that can't be, on a disk without a Trash, is tried again the next time.
            case .there: if (try? discard(file.url)) != nil { removed.insert(file.path) }
            case .gone: removed.insert(file.path)
            case .unreachable: break
            }
        }
        files.removeAll { removed.contains($0.path) }
        save()
    }

    private func isInFolder(_ file: SpottedFile) -> Bool {
        file.url.deletingLastPathComponent().standardizedFileURL.path() == folder.standardizedFileURL.path()
    }

    // MARK: List

    private func load() {
        guard let list else { return }
        if let data = try? Data(contentsOf: list) {
            files = (try? JSONDecoder().decode([SpottedFile].self, from: data)) ?? []
            return
        }
        // The first time: only Soundiver puts sounds in its standard folder.
        let found = (try? FileManager.default.contentsOfDirectory(at: standardFolder, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        files = found.filter { $0.pathExtension.lowercased() == "wav" }.compactMap {
            SpottedFile($0, target: nil, date: (try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate)
        }
        save()
    }

    private func save() {
        guard let list, let data = try? JSONEncoder().encode(files) else { return }
        try? data.write(to: list, options: .atomic)
    }
}
