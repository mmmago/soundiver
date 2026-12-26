import Foundation
import Observation

/// The saved chains, in "FX Presets.json" next to the library.
@MainActor @Observable
final class EffectPresets {
    private(set) var presets: [EffectPreset] = []
    @ObservationIgnored private let location: URL

    static var defaultLocation: URL {
        LibraryStore.defaultLocation.deletingLastPathComponent().appending(path: "FX Presets.json")
    }

    init(location: URL = EffectPresets.defaultLocation) {
        self.location = location
        presets = (try? Data(contentsOf: location)).flatMap { try? JSONDecoder().decode([EffectPreset].self, from: $0) } ?? []
    }

    /// Replaces the one with the same name, whatever its case.
    func save(_ preset: EffectPreset) throws {
        var presets = presets.filter { $0.name.caseInsensitiveCompare(preset.name) != .orderedSame }
        presets.append(preset)
        presets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        try write(presets)
    }

    func delete(_ preset: EffectPreset) throws {
        try write(presets.filter { $0.name != preset.name })
    }

    private func write(_ presets: [EffectPreset]) throws {
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(presets).write(to: location, options: .atomic)
        self.presets = presets
    }
}
