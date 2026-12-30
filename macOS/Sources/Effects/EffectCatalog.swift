import AVFoundation
import Observation

/// The effects installed on the Mac: Audio Units, and the effects of the VST3 bundles.
@MainActor @Observable
final class EffectCatalog {
    struct ScanProgress: Equatable {
        var done: Int
        var total: Int
    }

    private(set) var plugins: [EffectPlugin] = []
    /// Shown first in the list, in the order they were pinned.
    private(set) var pinned: [EffectPlugin.Kind] = UserDefaults.soundiver.data(forKey: "pinnedEffects")
        .flatMap { try? JSONDecoder().decode([EffectPlugin.Kind].self, from: $0) } ?? []
    /// "All" leaves out the Audio Units that are also there as VST3 (Settings → Edit).
    var hidesDuplicates = UserDefaults.soundiver.object(forKey: "hidesDuplicateEffects") as? Bool ?? true {
        didSet { UserDefaults.soundiver.set(hidesDuplicates, forKey: "hidesDuplicateEffects") }
    }
    /// While new plugins are being read, then tried.
    private(set) var scan: ScanProgress?
    /// Whether they have been looked for since the app was opened: before, there are none.
    private(set) var isListed = false
    /// The channels each effect takes, by `EffectChannels.key`.
    private(set) var channels: [String: EffectChannels.Entry] = EffectChannels.loadCache()
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var audioUnits: [EffectPlugin] = []
    @ObservationIgnored private var audioUnitVersions: [EffectPlugin.Kind: UInt32] = [:]
    @ObservationIgnored private var vst3: [String: [EffectPlugin]] = [:]

    /// Looks for them, each time the list is opened: only new and changed VST3 bundles are read again, and only new and changed plugins tried.
    /// Never on the main thread but for the Audio Units: with hundreds of bundles and an antivirus that looks at each one, it's long enough to be felt.
    /// The effects known since the last time are shown meanwhile.
    func load() {
        guard !isLoading else { return }
        isLoading = true
        (audioUnits, audioUnitVersions) = Self.audioUnits()
        Task {
            let listing = await Task.detached(priority: .userInitiated) { VST3Listing() }.value
            vst3 = listing.plugins
            publish()
            isListed = true
            await read(listing)
            scan = nil
            isLoading = false
        }
    }

    /// Reads the new bundles, then tries the new plugins. What is found is shown and saved as it goes, but only now and then: each time, the whole list is made again.
    /// Without `saves`, for the tests, nothing of it is written.
    func read(_ listing: VST3Listing, saves: Bool = true) async {
        let unread = listing.unread
        let untried = await untried()
        guard !unread.isEmpty || !untried.isEmpty else { return }
        scan = ScanProgress(done: 0, total: unread.count + untried.count)
        var cache = listing.cache, found: [String: [EffectPlugin]] = [:]
        var pause = ScanPause()
        func showFound() {
            vst3.merge(found) { _, new in new }
            found = [:]
            publish()
        }
        await Self.forEach(unread, { (VST3Scanner.modified($0), await VST3Scanner.scan($0)) }) { bundle, result in
            let path = bundle.path(percentEncoded: false), (modified, classes) = result
            cache[path] = VST3Scanner.Entry(modified: modified, classes: classes)
            found[path] = (classes ?? []).filter(\.isEffect).map { $0.plugin(in: bundle) }
            scan?.done += 1
            if pause.isOver(.show) { showFound() }
            if saves, pause.isOver(.save) { Self.save(cache) }
        }
        if !unread.isEmpty {
            showFound()
            if saves { Self.save(cache) }
        }
        // The effects of the bundles just read too.
        let toTry = await self.untried()
        // Not in one line: "scan" would be read while it's being changed, which Swift stops the app for.
        let done = scan?.done ?? 0
        scan?.total = done + toTry.count
        var accepted: [String: EffectChannels.Entry] = [:]
        func keepAccepted() {
            // What was refused meanwhile stays so.
            channels.merge(accepted) { old, new in old.stamp == new.stamp ? old : new }
            accepted = [:]
        }
        let versions = audioUnitVersions
        await Self.forEach(toTry, { kind in EffectChannels.Entry(stamp: EffectChannels.stamp(of: kind, audioUnitVersions: versions), channels: await EffectChannels.probe(kind)) }) { kind, entry in
            if let key = EffectChannels.key(kind) { accepted[key] = entry }
            scan?.done += 1
            if pause.isOver(.show) { keepAccepted() }
            if saves, pause.isOver(.save) { keepAccepted(); Self.save(channels) }
        }
        if !toTry.isEmpty {
            keepAccepted()
            if saves { Self.save(channels) }
        }
    }

    /// Whether `plugin` can take `channels`: when it isn't known, yes.
    func accepts(_ plugin: EffectPlugin, channels count: Int) -> Bool {
        EffectChannels.accepts(EffectChannels.key(plugin.kind).flatMap { channels[$0] }, channels: count)
    }

    /// A plugin of the chain that couldn't take the sound's channels: it isn't offered for them again.
    func refuse(_ plugin: EffectPlugin, channels count: Int) {
        guard let key = EffectChannels.key(plugin.kind) else { return }
        var entry = channels[key] ?? EffectChannels.Entry(stamp: EffectChannels.stamp(of: plugin.kind, audioUnitVersions: audioUnitVersions), channels: nil)
        guard !entry.refused.contains(count) else { return }
        entry.refused.append(count)
        channels[key] = entry
        Self.save(channels)
    }

    /// Those of the list that were never tried, or have changed since: their date is read from the disk.
    private func untried() async -> [EffectPlugin.Kind] {
        let kinds = plugins.map(\.kind), known = channels.mapValues(\.stamp), versions = audioUnitVersions
        return await Task.detached(priority: .userInitiated) {
            kinds.filter { kind in EffectChannels.key(kind).map { known[$0] != EffectChannels.stamp(of: kind, audioUnitVersions: versions) } ?? false }
        }.value
    }

    /// One after the other, in the order they're asked for.
    private static let saving = DispatchQueue(label: "EffectCatalog.saving", qos: .utility)
    private static func save(_ cache: [String: VST3Scanner.Entry]) { saving.async { VST3Scanner.saveCache(cache) } }
    private static func save(_ cache: [String: EffectChannels.Entry]) { saving.async { EffectChannels.saveCache(cache) } }

    /// How many plugins are loaded at once: half of the processors at most, the rest is for what the user does.
    private static let scanners = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))

    /// `work` on each item, a few at a time since each loads a plugin, and `done` with each result as it comes.
    private static func forEach<Item: Sendable, Result: Sendable>(_ items: [Item], _ work: @escaping @Sendable (Item) async -> Result,
                                                                done: (Item, Result) -> Void) async {
        await withTaskGroup(of: (Item, Result).self) { group in
            var next = items.makeIterator()
            for _ in 0..<scanners { if let item = next.next() { group.addTask { (item, await work(item)) } } }
            for await (item, result) in group {
                done(item, result)
                if let item = next.next() { group.addTask { (item, await work(item)) } }
            }
        }
    }

    func isPinned(_ plugin: EffectPlugin) -> Bool { pinned.contains(plugin.kind) }

    func setPinned(_ isPinned: Bool, _ plugin: EffectPlugin) {
        pinned.removeAll { $0 == plugin.kind }
        if isPinned { pinned.append(plugin.kind) }
        UserDefaults.soundiver.set(try? JSONEncoder().encode(pinned), forKey: "pinnedEffects")
    }

    private func publish() {
        // Not its own: the Host would receive what it sends.
        let plugins = (audioUnits + vst3.values.flatMap { $0 }).filter { $0.manufacturer != "Soundiver" }.sorted {
            ($0.manufacturer.lowercased(), $0.name.lowercased(), $0.format.rawValue) < ($1.manufacturer.lowercased(), $1.name.lowercased(), $1.format.rawValue)
        }
        if plugins != self.plugins { self.plugins = plugins }
    }
}
