import AudioToolbox
import Foundation

/// An effect that can go in the chain: an Audio Unit, or an effect of a VST3 bundle.
struct EffectPlugin: Codable, Hashable, Sendable, Identifiable {
    enum Kind: Codable, Hashable, Sendable {
        case audioUnit(type: UInt32, subtype: UInt32, manufacturer: UInt32)
        /// nil classID: the bundle hasn't been read yet, its first effect is taken.
        case vst3(path: String, classID: String?)
    }

    enum Format: String, Codable, CaseIterable, Sendable {
        case audioUnit, vst3

        var title: String {
            switch self {
            case .audioUnit: "AU"
            case .vst3: "VST3"
            }
        }
    }

    let kind: Kind
    let name: String
    let manufacturer: String
    /// Such as "Reverb" or "EQ". Can be empty.
    var category = ""

    var id: Kind { kind }

    var format: Format {
        switch kind {
        case .audioUnit: .audioUnit
        case .vst3: .vst3
        }
    }

    /// Without the Audio Units that are also there as VST3: the same name, by the same maker. Their makers don't always write their own name in the same way
    /// ("Universal Audio", "Universal Audio, Inc."): the same first word is enough.
    static func withoutDuplicates(_ plugins: [EffectPlugin], keeping isKept: (EffectPlugin) -> Bool = { _ in false }) -> [EffectPlugin] {
        func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        var makers: [String: Set<String>] = [:]
        for plugin in plugins where plugin.format == .vst3 { makers[plugin.name.lowercased().trimmingCharacters(in: .whitespaces), default: []].insert(words(plugin.manufacturer).first ?? "") }
        return plugins.filter { plugin in
            guard plugin.format == .audioUnit, !isKept(plugin), let others = makers[plugin.name.lowercased().trimmingCharacters(in: .whitespaces)] else { return true }
            let maker = words(plugin.manufacturer).first ?? ""
            // One that doesn't say who made it is taken for the same.
            return !(maker.isEmpty || others.contains("") || others.contains(maker))
        }
    }

    var componentDescription: AudioComponentDescription? {
        guard case .audioUnit(let type, let subtype, let manufacturer) = kind else { return nil }
        return AudioComponentDescription(componentType: type, componentSubType: subtype, componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)
    }
}
