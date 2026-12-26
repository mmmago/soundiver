import Foundation

/// Listens, in the background, to the sounds of the databases shown in the universe that haven't been listened to yet
/// (`SoundFeatures`), and keeps what it finds in the library. A sound asked for (`request`) comes first.
actor FeatureQueue {
    private let store: LibraryStore
    private var databases: [Int64] = []
    /// Root of each database: when it's gone, the disk was unplugged.
    private var roots: [Int64: String] = [:]
    private var isStopped = true
    private var urgent: [Int64] = []
    private var backlog: [Int64] = []
    private var busy: Set<Int64> = []
    /// Not found on disk: not asked for again until the next start.
    private var skipped: Set<Int64> = []
    private var finished: [Int64] = []
    private var workers = 0
    private static let workerCount = 4

    init(store: LibraryStore) { self.store = store }

    /// Only the databases whose disk is there.
    func start(databases: [Int64], roots: [Int64: String]) {
        self.databases = databases
        self.roots = roots
        isStopped = databases.isEmpty
        backlog = []
        skipped = []
        addWorkers()
    }

    func stop() {
        isStopped = true
        backlog = []
    }

    func request(_ id: Int64) {
        guard !busy.contains(id), !urgent.contains(id) else { return }
        urgent.append(id)
        addWorkers()
    }

    /// The sounds listened to since the last call, and whether there is still some to do.
    func takeFinished() -> (ids: [Int64], isWorking: Bool) {
        defer { finished = [] }
        return (finished, workers > 0)
    }

    private func addWorkers() {
        while workers < Self.workerCount, !urgent.isEmpty || !isStopped {
            workers += 1
            Task.detached(priority: .utility) { await self.work() }
        }
    }

    private nonisolated func work() async {
        // Their FFT setups are kept from one sound to the next, in this worker only.
        var analyzers: [Int: SpectralAnalyzer] = [:]
        while let id = await next() {
            let outcome = Self.listen(to: id, store: store, analyzers: &analyzers)
            await finished(id, outcome)
        }
    }

    private enum Outcome { case listened, missing, unplugged }

    private func next() -> Int64? {
        while let id = urgent.popLast() {
            if busy.insert(id).inserted { return id }
        }
        if !isStopped, backlog.isEmpty {
            let pending = (try? store.filesWithoutFeatures(in: databases, excluding: skipped.union(busy), limit: 500)) ?? []
            backlog = pending.reversed()
        }
        while !isStopped, let id = backlog.popLast() {
            if busy.insert(id).inserted { return id }
        }
        workers -= 1
        return nil
    }

    private func finished(_ id: Int64, _ outcome: Outcome) {
        busy.remove(id)
        switch outcome {
        case .listened: finished.append(id)
        case .missing: skipped.insert(id)
        case .unplugged:
            skipped.insert(id)
            // The disk is gone: the rest would be missing too.
            if roots.values.contains(where: { !FileManager.default.fileExists(atPath: $0) }) { stop() }
        }
    }

    private nonisolated static func listen(to id: Int64, store: LibraryStore, analyzers: inout [Int: SpectralAnalyzer]) -> Outcome {
        guard let file = try? store.files([id]).first else { return .missing }
        guard FileManager.default.fileExists(atPath: file.path) else { return .unplugged }
        var thumbnail = file.thumbnail
        // Its loudest parts are listened to: they're found in its thumbnail, made now if it isn't there yet.
        if thumbnail == nil, file.peaksState == .pending {
            thumbnail = try? Thumbnail(of: file.url)
            try? store.savePeaks(thumbnail, for: id)
        }
        let features: SoundFeatures?
        do {
            features = try SoundFeatures.analyze(file.url, thumbnail: thumbnail, analyzers: &analyzers)
        } catch is CancellationError {
            return .missing
        } catch {
            // Unreadable: kept as such until the file changes.
            features = nil
        }
        do { try store.saveFeatures(features, for: id) } catch { return .missing }
        return .listened
    }
}
