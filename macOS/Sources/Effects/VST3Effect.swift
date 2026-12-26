import AppKit

/// An effect of a VST3 bundle, loaded in the app.
final class VST3Effect: EffectProcessor, @unchecked Sendable {
    let plugin: SDVST3Plugin
    private var sampleRate = 48000.0

    @MainActor init(path: String, classID: String?) throws {
        plugin = try SDVST3Plugin(bundleAtPath: path, classID: classID)
    }

    @MainActor func prepare(sampleRate: Double, channels: Int, offline: Bool) throws {
        try plugin.prepare(withSampleRate: sampleRate, channels: channels, arrangement: Self.arrangement(channels: channels),
                           maximumFrames: EffectPass.maximumFrames, offline: offline)
        self.sampleRate = sampleRate
    }

    func process(_ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {
        plugin.process(channels, count: count, frames: frames)
    }

    @MainActor func reset() { plugin.reset() }
    @MainActor var latency: Int { plugin.latency }
    @MainActor var tail: Double { plugin.tail == .max ? .infinity : Double(plugin.tail) / sampleRate }

    @MainActor func state() throws -> Data {
        guard let state = plugin.state() else { throw EffectError.noState }
        return state
    }

    @MainActor func restore(_ state: Data) throws { try plugin.restoreState(state) }
    @MainActor func close() { plugin.close() }

    @MainActor var parameters: [EffectParameter] {
        var parameters: [EffectParameter] = []
        plugin.enumerateParameters { id, name in parameters.append(EffectParameter(travel: .init(id: UInt64(id)), name: name)) }
        return parameters
    }
    @MainActor func value(of parameter: UInt64) -> Double? { plugin.value(ofParameter: UInt32(truncatingIfNeeded: parameter)) }
    @MainActor func setValue(_ value: Double, of parameter: UInt64) { plugin.setValue(value, ofParameter: UInt32(truncatingIfNeeded: parameter)) }
    func moveParameter(_ parameter: UInt64, to value: Double) { plugin.moveParameter(UInt32(truncatingIfNeeded: parameter), to: value) }
    @MainActor func showValue(_ value: Double, of parameter: UInt64) { plugin.showValue(value, ofParameter: UInt32(truncatingIfNeeded: parameter)) }
    @MainActor func watchParameters(_ touched: (@MainActor (UInt64) -> Void)?) {
        plugin.parameterTouched = touched.map { touched in { id in MainActor.assumeIsolated { touched(UInt64(id)) } } }
    }

    /// VST3 speakers, in the order of the app's channels (L R C LFE Ls Rs), which is also theirs.
    static func arrangement(channels: Int) -> UInt64 {
        guard channels <= 6, let format = ChannelFormat.guess(channels: channels) else { return channels >= 64 ? .max : (1 << UInt64(channels)) - 1 }
        return format.speakers.reduce(0) { $0 | bit($1) }
    }

    private static func bit(_ speaker: Speaker) -> UInt64 {
        switch speaker {
        case .mono: 1 << 19
        case .left: 1 << 0
        case .right: 1 << 1
        case .center: 1 << 2
        case .lfe: 1 << 3
        case .leftSurround: 1 << 4
        case .rightSurround: 1 << 5
        default: 0
        }
    }
}
