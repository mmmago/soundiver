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
    /// The channels each effect takes, by `EffectChannels.key`.
    private(set) var channels: [String: EffectChannels.Entry] = EffectChannels.loadCache()
    @ObservationIgnored private var audioUnits: [EffectPlugin] = []
    @ObservationIgnored private var audioUnitVersions: [EffectPlugin.Kind: UInt32] = [:]
    @ObservationIgnored private var vst3: [String: [EffectPlugin]] = [:]

    /// Looks for them, each time the list is opened: only new and changed VST3 bundles are read again, and only new and changed plugins tried.
    func load() {
        guard scan == nil else { return }
        (audioUnits, audioUnitVersions) = Self.audioUnits()
        let bundles = VST3Scanner.bundles()
        var cache = VST3Scanner.loadCache()
        var unread: [URL] = []
        vst3 = [:]
        for bundle in bundles {
            let path = bundle.path(percentEncoded: false)
            if let classes = VST3Scanner.moduleInfo(of: bundle) {
                vst3[path] = classes.filter(\.isEffect).map { $0.plugin(in: bundle) }
            } else if let entry = cache[path], entry.modified == VST3Scanner.modified(bundle) {
                vst3[path] = (entry.classes ?? []).filter(\.isEffect).map { $0.plugin(in: bundle) }
            } else {
                // Shown by its name until it's read.
                vst3[path] = [EffectPlugin(kind: .vst3(path: path, classID: nil), name: bundle.deletingPathExtension().lastPathComponent, manufacturer: "")]
                unread.append(bundle)
            }
        }
        publish()
        let untried = plugins.map(\.kind).filter(isUntried)
        guard !unread.isEmpty || !untried.isEmpty else { return }
        scan = ScanProgress(done: 0, total: unread.count + untried.count)
        Task {
            await Self.forEach(unread, { await VST3Scanner.scan($0) }) { bundle, classes in
                let path = bundle.path(percentEncoded: false)
                cache[path] = VST3Scanner.Entry(modified: VST3Scanner.modified(bundle), classes: classes)
                vst3[path] = (classes ?? []).filter(\.isEffect).map { $0.plugin(in: bundle) }
                scan?.done += 1
                publish()
            }
            if !unread.isEmpty { VST3Scanner.saveCache(cache) }
            // The effects of the bundles just read too.
            let toTry = plugins.map(\.kind).filter(isUntried)
            let done = scan?.done ?? 0
            scan?.total = done + toTry.count
            await Self.forEach(toTry, EffectChannels.probe) { kind, accepted in
                if let key = EffectChannels.key(kind) {
                    channels[key] = EffectChannels.Entry(stamp: EffectChannels.stamp(of: kind, audioUnitVersions: audioUnitVersions), channels: accepted)
                }
                scan?.done += 1
            }
            if !toTry.isEmpty { EffectChannels.saveCache(channels) }
            scan = nil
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
        EffectChannels.saveCache(channels)
    }

    private func isUntried(_ kind: EffectPlugin.Kind) -> Bool {
        guard let key = EffectChannels.key(kind) else { return false }
        return channels[key]?.stamp != EffectChannels.stamp(of: kind, audioUnitVersions: audioUnitVersions)
    }

    /// `work` on each item, a few at a time since each loads a plugin, and `done` with each result as it comes.
    private static func forEach<Item: Sendable, Result: Sendable>(_ items: [Item], _ work: @escaping @Sendable (Item) async -> Result,
                                                                done: (Item, Result) -> Void) async {
        await withTaskGroup(of: (Item, Result).self) { group in
            var next = items.makeIterator()
            for _ in 0..<4 { if let item = next.next() { group.addTask { (item, await work(item)) } } }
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
        plugins = (audioUnits + vst3.values.flatMap { $0 }).filter { $0.manufacturer != "Soundiver" }.sorted {
            ($0.manufacturer.lowercased(), $0.name.lowercased(), $0.format.rawValue) < ($1.manufacturer.lowercased(), $1.name.lowercased(), $1.format.rawValue)
        }
    }
}
