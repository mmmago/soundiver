import Foundation

/// Reads what the file list's columns need from the files (`FileDetails`), in the background and only while such a column is shown. The rows on screen come first.
actor DetailsQueue {
    private let store: LibraryStore
    private let ready: @Sendable (Int64) async -> Void
    /// Told once nothing is left to read.
    private let finished: @Sendable () async -> Void
    private var urgent: [Int64] = []
    private var backlog: [Int64] = []
    private var busy: Set<Int64> = []
    private var databases: [Int64] = []
    /// Those up to this one were gone through: a file that can't be read now, its disk being away, isn't tried over and over.
    private var last: Int64 = 0
    private var workers = 0
    private var hasRead = false

    init(store: LibraryStore, ready: @escaping @Sendable (Int64) async -> Void, finished: @escaping @Sendable () async -> Void) {
        self.store = store
        self.ready = ready
        self.finished = finished
    }

    /// Goes through these databases, from their start. None: stops.
    func start(databases: [Int64]) {
        self.databases = databases
        backlog = []
        last = 0
        if databases.isEmpty { urgent = [] } else { addWorkers() }
    }

    func request(_ id: Int64) {
        guard !databases.isEmpty, !busy.contains(id) else { return }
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
        while let id = await next() {
            let isRead = Self.read(id, store: store)
            await done(id, isRead: isRead)
        }
        await end()
    }

    private func next() -> Int64? {
        while let id = urgent.popLast() {
            if busy.insert(id).inserted { return id }
        }
        while true {
            if backlog.isEmpty, !databases.isEmpty {
                backlog = ((try? store.filesWithoutDetails(in: databases, after: last, limit: 400)) ?? []).reversed()
                last = backlog.first ?? last
            }
            guard let id = backlog.popLast() else {
                workers -= 1
                return nil
            }
            if busy.insert(id).inserted { return id }
        }
    }

    private func done(_ id: Int64, isRead: Bool) async {
        busy.remove(id)
        guard isRead else { return }
        hasRead = true
        await ready(id)
    }

    private func end() async {
        guard workers == 0, hasRead else { return }
        hasRead = false
        await finished()
    }

    private static func read(_ id: Int64, store: LibraryStore) -> Bool {
        guard let file = try? store.files([id]).first, file.details == nil, FileManager.default.fileExists(atPath: file.path) else { return false }
        return (try? store.saveDetails(FileDetails.read(file), for: id)) != nil
    }
}
