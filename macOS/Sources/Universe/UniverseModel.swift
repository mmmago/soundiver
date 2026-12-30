import Foundation
import Observation

/// Universe: the sounds of a database, placed so that those that sound alike are close, each category with its color.
/// The sounds are listened to once (`FeatureQueue`), then laid out (`UniverseMap`). While the listening goes on, the
/// universe fills up; it's laid out again while it's small, then the new sounds are placed among the others.
@MainActor @Observable
final class UniverseModel {
    static let similarCount = 12

    private(set) var isShown = false
    /// nil: every database.
    private(set) var databases: [Int64]?
    private(set) var map: UniverseMap?
    private(set) var progress = FeatureProgress()
    private(set) var isListening = false
    private(set) var isLayingOut = false
    /// The sound shown in the editor, and those that sound most like it.
    private(set) var selectedID: Int64?
    private(set) var similar: [SimilarSound] = []
    private(set) var legend: [CategoryCount] = []
    /// The sounds selected one after the other, for back and forward in the Similar Sounds panel.
    private(set) var history: [Int64] = []
    private(set) var historyIndex = -1
    /// Only this category is lit. `.some(nil)`: the sounds without one.
    var highlightedCategory: Int64?? = nil

    let commands = UniverseCommands()

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let queue: FeatureQueue
    @ObservationIgnored private var layoutTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// How many sounds had been listened to when the last layout was made (silent ones included).
    @ObservationIgnored private var laidOutProgress = 0
    @ObservationIgnored private var laidOutCount = 0
    @ObservationIgnored private var pendingIDs: [Int64] = []
    /// Selected by going back or forward: not added to the history again.
    @ObservationIgnored private var steppingTo: Int64?
    private static let historyLimit = 200

    init(store: LibraryStore) {
        self.store = store
        queue = FeatureQueue(store: store)
    }

    // MARK: Showing

    /// `databases` nil: all of them. `connected`: those whose disk is there, which can be listened to.
    func show(databases: [Int64]?, connected: [SoundDatabase]) {
        isShown = true
        let listened = connected.filter { databases?.contains($0.id) ?? true }
        if databases != self.databases || map == nil && layoutTask == nil {
            self.databases = databases
            map = nil
            legend = []
            similar = []
            highlightedCategory = nil
            laidOutCount = 0
            laidOutProgress = 0
            pendingIDs = []
            layoutTask?.cancel()
            layoutTask = nil
            layOut()
        }
        let roots = Dictionary(listened.map { ($0.id, $0.root) }, uniquingKeysWith: { a, _ in a })
        Task { await queue.start(databases: listened.map(\.id), roots: roots) }
        isListening = !listened.isEmpty
        startPolling()
        requestSelected()
    }

    /// `listening`: it goes on, so that the universe is ready next time.
    func hide(listening: Bool = true) {
        isShown = false
        if !listening { Task { await queue.stop() } }
    }

    /// A database was removed, or the disks changed.
    func forget() {
        hide()
        layoutTask?.cancel()
        layoutTask = nil
        pollTask?.cancel()
        pollTask = nil
        databases = nil
        map = nil
        legend = []
        similar = []
        Task { await queue.stop() }
    }

    // MARK: Selection

    func select(_ id: Int64?) {
        guard id != selectedID else { return }
        selectedID = id
        if let id, id != steppingTo { record(id) }
        steppingTo = nil
        updateSimilar()
        requestSelected()
    }

    // MARK: History

    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex < history.count - 1 }

    /// The sound before (-1) or after (1) in the history, which becomes the current one; the caller selects it.
    func step(_ offset: Int) -> Int64? {
        let target = historyIndex + offset
        guard history.indices.contains(target) else { return nil }
        historyIndex = target
        steppingTo = history[target]
        return history[target]
    }

    /// A new sound: what was ahead of the current one is dropped.
    private func record(_ id: Int64) {
        if historyIndex < history.count - 1 { history.removeSubrange((historyIndex + 1)...) }
        if history.last != id { history.append(id) }
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        historyIndex = history.count - 1
    }

    /// Not listened to yet: it comes first.
    private func requestSelected() {
        guard let id = selectedID, id > 0, isShown, map?.index[id] == nil else { return }
        Task { await queue.request(id) }
        startPolling()
    }

    func categoriesChanged() {
        guard let map, !isLayingOut else { return }
        let databases = databases
        Task {
            guard let categories = try? await Self.categoryIDs(store, databases) else { return }
            guard let current = self.map, current.version == map.version else { return }
            self.map = current.recategorized(categories)
            updateLegend()
            updateSimilar()
        }
    }

    // MARK: Layout

    private func layOut() {
        guard layoutTask == nil else { return }
        isLayingOut = true
        laidOutProgress = progress.done
        let databases = databases
        let store = store
        layoutTask = Task {
            let built = await Task.detached(priority: .userInitiated) { () -> UniverseMap? in
                guard let set = try? store.featureSet(in: databases), !set.isEmpty else { return nil }
                return UniverseMap.build(set)
            }.value
            guard !Task.isCancelled else { return }
            layoutTask = nil
            isLayingOut = false
            guard let built else { return }
            laidOutCount = built.count
            map = built
            updateLegend()
            updateSimilar()
        }
    }

    /// Small: laid out again each time it has doubled, so that its shape is that of the whole database.
    /// Then the new sounds are placed among the others.
    private var needsNewLayout: Bool {
        laidOutCount < UniverseMap.landmarkCount && progress.done >= max(laidOutProgress * 2, laidOutProgress + 50)
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task {
            while !Task.isCancelled {
                let (finished, isWorking) = await queue.takeFinished()
                pendingIDs += finished
                await refreshProgress()
                if layoutTask == nil {
                    if map == nil || needsNewLayout {
                        pendingIDs = []
                        if progress.done > 0 { layOut() }
                    } else if !pendingIDs.isEmpty {
                        await place(pendingIDs)
                        pendingIDs = []
                    }
                }
                isListening = isWorking
                if !isWorking, layoutTask == nil, pendingIDs.isEmpty {
                    // Finished: one last layout if the universe was made with too few sounds.
                    if needsNewLayout || map == nil && progress.done > 0 { layOut() }
                    break
                }
                try? await Task.sleep(for: .seconds(1))
            }
            pollTask = nil
        }
    }

    private func refreshProgress() async {
        let databases = databases
        let store = store
        let counted = try? await Task.detached(priority: .utility) { try store.featureProgress(in: databases) }.value
        if let counted { progress = FeatureProgress(done: counted.done, total: counted.total) }
    }

    private func place(_ ids: [Int64]) async {
        guard let map else { return }
        let databases = databases
        let store = store
        let placed = await Task.detached(priority: .utility) { () -> UniverseMap? in
            guard let set = try? store.featureSet(in: databases, only: ids), !set.isEmpty else { return nil }
            return map.adding(set)
        }.value
        // Laid out again in the meantime.
        guard let placed, self.map?.version == map.version, layoutTask == nil else { return }
        self.map = placed
        updateLegend()
        if let selectedID, ids.contains(selectedID) || similar.isEmpty { updateSimilar() }
    }

    private nonisolated static func categoryIDs(_ store: LibraryStore, _ databases: [Int64]?) async throws -> [Int64: Int64] {
        try await Task.detached(priority: .userInitiated) { try store.categoryIDs(in: databases) }.value
    }

    // MARK: Panels

    private func updateLegend() {
        guard let map else { return legend = [] }
        var counts: [Int64?: Int] = [:]
        for category in map.categories { counts[category, default: 0] += 1 }
        legend = counts.map { CategoryCount(categoryID: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.id < $1.id }
    }

    private func updateSimilar() {
        guard let selectedID, let map else { return similar = [] }
        let nearest = map.nearest(to: selectedID, count: Self.similarCount)
        let files = Dictionary(((try? store.files(nearest.map(\.id))) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        similar = nearest.compactMap { neighbor in
            files[neighbor.id].map { SimilarSound(id: $0.id, name: $0.name, categoryID: $0.categoryID, duration: $0.duration, closeness: neighbor.closeness) }
        }
    }
}
