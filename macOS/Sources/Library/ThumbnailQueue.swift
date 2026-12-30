import Foundation

/// Draws the waveforms of the file list in the background: those on screen first, then all the others. Stopped, only those asked for,
/// which are then forgotten when the app is closed (`WaveformDrawing`).
actor ThumbnailQueue {
    private let store: LibraryStore
    private let ready: @Sendable (Int64) async -> Void
    private var urgent: [Int64] = []
    private var backlog: [Int64] = []
    private var busy: Set<Int64> = []
    /// Those that are left to go through, the first one from after `last`: a file that can't be read now, being moved or its disk away, isn't tried over and over.
    private var databases: [Int64] = []
    private var last: Int64 = 0
    private var workers = 0
    private var isStopped = false
    /// Nothing is being read nor waits to be.
    var isIdle: Bool { workers == 0 }

    init(store: LibraryStore, ready: @escaping @Sendable (Int64) async -> Void) {
        self.store = store
        self.ready = ready
    }

    /// Goes through the files without a waveform in these databases, from their start.
    func start(databases: [Int64]) {
        self.databases = databases
        isStopped = false
        backlog = []
        last = 0
        addWorkers()
    }

    /// The files being read are finished.
    func stop() {
        databases = []
        isStopped = true
        backlog = []
        urgent = []
    }

    func request(_ id: Int64) {
        guard !busy.contains(id) else { return }
        urgent.removeAll { $0 == id }
        urgent.append(id)
        if urgent.count > 200 { urgent.removeFirst() }
        addWorkers()
    }

    private func addWorkers() {
        while workers < 4 {
            workers += 1
            Task.detached(priority: .utility) { await self.work() }
        }
    }

    private nonisolated func work() async {
        while let (id, isKept) = await next() {
            let isDrawn = Self.draw(id, isKept: isKept, store: store)
            await finished(id, isDrawn: isDrawn)
        }
    }

    private func next() -> (id: Int64, isKept: Bool)? {
        while let id = urgent.popLast() {
            if busy.insert(id).inserted { return (id, !isStopped) }
        }
        while true {
            while let id = backlog.popLast() {
                if busy.insert(id).inserted { return (id, true) }
            }
            guard let database = databases.first else {
                workers -= 1
                return nil
            }
            backlog = ((try? store.pendingPeaks(in: database, after: last, limit: 400)) ?? []).reversed()
            last = backlog.first ?? 0
            if backlog.isEmpty { databases.removeFirst() }
        }
    }

    private func finished(_ id: Int64, isDrawn: Bool) async {
        busy.remove(id)
        // Otherwise its row would ask for it again at once.
        if isDrawn { await ready(id) }
    }

    /// Whether there is something new to show.
    private static func draw(_ id: Int64, isKept: Bool, store: LibraryStore) -> Bool {
        guard let file = try? store.files([id]).first, file.peaksState == .pending else { return false }
        // One drawn for this session only has to be saved.
        let thumbnail = file.thumbnail ?? (try? Thumbnail(of: file.url))
        // Unplugged rather than unreadable: it will be drawn next time.
        if thumbnail == nil, !FileManager.default.fileExists(atPath: file.path) { return false }
        if isKept { return (try? store.savePeaks(thumbnail, for: id)) != nil }
        guard let thumbnail else { return false }
        return (try? store.saveSessionPeaks(thumbnail, for: id)) != nil
    }
}
