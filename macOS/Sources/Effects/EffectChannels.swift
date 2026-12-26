import AVFoundation

/// The numbers of channels each effect takes, so that the list only shows those that can take the sound's.
/// Neither Audio Units nor VST3s say it reliably: `PluginScanner` tries each one, once per version of the plugin, in a process of its own.
enum EffectChannels {
    /// The numbers tried. Others are taken as accepted.
    static let tried: Set<Int> = [1, 2, 3, 4, 5, 6, 8]

    struct Entry: Codable, Sendable {
        /// The Audio Unit's version, or the VST3 bundle's date: when it changes, the plugin is tried again.
        let stamp: String
        /// nil when the plugin couldn't be tried: it crashed, hung or wouldn't load.
        var channels: [Int]?
        /// Refused when they were really used, although the scanner found them accepted.
        var refused: [Int] = []
    }

    /// nil for a VST3 bundle that hasn't been read yet.
    static func key(_ kind: EffectPlugin.Kind) -> String? {
        switch kind {
        case .audioUnit(let type, let subtype, let manufacturer): "au:\(type):\(subtype):\(manufacturer)"
        case .vst3(let path, let classID): classID.map { "vst3:\($0):\(path)" }
        }
    }

    static func stamp(of kind: EffectPlugin.Kind, audioUnitVersions: [EffectPlugin.Kind: UInt32]) -> String {
        switch kind {
        case .audioUnit: "\(audioUnitVersions[kind] ?? 0)"
        case .vst3(let path, _): "\(VST3Scanner.modified(URL(filePath: path)).timeIntervalSinceReferenceDate)"
        }
    }

    /// Whether an effect can be used with `channels`. Unknown is yes. A mono sound can go through a stereo plugin, see `EffectStage.throughStereo`.
    static func accepts(_ entry: Entry?, channels: Int) -> Bool {
        guard let entry else { return true }
        if entry.refused.contains(channels) { return false }
        guard let accepted = entry.channels, tried.contains(channels) else { return true }
        return channels == 1 ? accepted.contains(1) || accepted.contains(2) : accepted.contains(channels)
    }

    static var cacheLocation: URL {
        LibraryStore.defaultLocation.deletingLastPathComponent().appending(path: "Effect Channels.json")
    }

    static func loadCache() -> [String: Entry] {
        (try? Data(contentsOf: cacheLocation)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    static func saveCache(_ cache: [String: Entry]) {
        try? FileManager.default.createDirectory(at: cacheLocation.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: cacheLocation, options: .atomic)
    }

    /// Tries the plugin in the scanner. nil when it fails.
    static func probe(_ kind: EffectPlugin.Kind) async -> [Int]? {
        let arguments: [String]
        switch kind {
        case .audioUnit(let type, let subtype, let manufacturer): arguments = ["--au-channels", "\(type)", "\(subtype)", "\(manufacturer)"]
        case .vst3(let path, let classID?): arguments = ["--channels", classID, path]
        case .vst3(_, nil): return nil
        }
        return await ScannerProcess.run(arguments, timeout: .seconds(20))?["channels"] as? [Int]
    }
}
