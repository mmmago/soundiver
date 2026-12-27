import Foundation
import Testing
@testable import Soundiver

@Suite struct EffectDuplicatesTests {
    private func plugin(_ name: String, _ maker: String, _ format: EffectPlugin.Format) -> EffectPlugin {
        let kind: EffectPlugin.Kind = format == .vst3 ? .vst3(path: "/\(maker)/\(name).vst3", classID: nil) : .audioUnit(type: 1, subtype: UInt32(truncatingIfNeeded: name.hashValue), manufacturer: UInt32(truncatingIfNeeded: maker.hashValue))
        return EffectPlugin(kind: kind, name: name, manufacturer: maker)
    }

    @Test func onlyTheVST3OfTwo() {
        let plugins = [
            plugin("Pro-Q", "FabFilter", .audioUnit), plugin("Pro-Q", "FabFilter", .vst3),
            plugin("1176", "Universal Audio", .audioUnit), plugin("1176", "Universal Audio, Inc.", .vst3),
            // Only there once, or by someone else.
            plugin("AUDelay", "Apple", .audioUnit), plugin("Delay", "Apple", .audioUnit), plugin("Delay", "Valhalla", .vst3), plugin("Volcano (Mono)", "FabFilter", .audioUnit), plugin("Volcano", "FabFilter", .vst3)
        ]
        func titles(_ plugins: [EffectPlugin]) -> [String] { plugins.map { "\($0.name) \($0.format.title)" } }
        #expect(titles(EffectPlugin.withoutDuplicates(plugins)) == ["Pro-Q VST3", "1176 VST3", "AUDelay AU", "Delay AU", "Delay VST3", "Volcano (Mono) AU", "Volcano VST3"])
        #expect(EffectPlugin.withoutDuplicates(plugins) { $0.name == "Pro-Q" }.count == 8)
        // Without a VST3, for a sound that it can't take for instance, nothing goes.
        let units = plugins.filter { $0.format == .audioUnit }
        #expect(EffectPlugin.withoutDuplicates(units) == units)
    }
}
