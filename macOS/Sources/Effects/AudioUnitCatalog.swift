import AVFoundation

extension EffectCatalog {
    /// The Audio Units installed on the Mac, with their versions.
    static func audioUnits() -> ([EffectPlugin], [EffectPlugin.Kind: UInt32]) {
        let components = [kAudioUnitType_Effect, kAudioUnitType_MusicEffect].flatMap { type in
            AVAudioUnitComponentManager.shared().components(matching: AudioComponentDescription(componentType: type, componentSubType: 0, componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0))
        }
        .filter { $0.audioComponentDescription.componentManufacturer != EffectChainUnit.componentDescription.componentManufacturer }
        var versions: [EffectPlugin.Kind: UInt32] = [:]
        let plugins = components.map { component in
            let description = component.audioComponentDescription
            let plugin = EffectPlugin(kind: .audioUnit(type: description.componentType, subtype: description.componentSubType, manufacturer: description.componentManufacturer),
                                      name: component.name, manufacturer: component.manufacturerName, category: component.userTagNames.first ?? component.allTagNames.first ?? "")
            versions[plugin.kind] = UInt32(component.version)
            return plugin
        }
        return (plugins, versions)
    }
}

extension EffectPlugin.Format {
    /// Those the list of effects lets the user choose between.
    static let offered: [Self] = [.vst3, .audioUnit]
}
