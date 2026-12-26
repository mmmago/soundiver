import Foundation

/// A plugin in a chain. Everything but `process` is for the main thread.
protocol EffectProcessor: AnyObject, Sendable {
    /// Throws when the plugin can't take this many channels.
    @MainActor func prepare(sampleRate: Double, channels: Int, offline: Bool) throws
    /// In place, at most `EffectPass.maximumFrames` at a time, on the audio thread.
    func process(_ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int)
    /// Forgets what it was still sounding.
    @MainActor func reset()
    /// In frames.
    @MainActor var latency: Int { get }
    /// In seconds: how long it can go on sounding after the sound has ended. Infinity for ever.
    @MainActor var tail: Double { get }
    /// All its settings, for a preset or for another instance.
    @MainActor func state() throws -> Data
    @MainActor func restore(_ state: Data) throws
    @MainActor func close()

    // MARK: Its settings, moved from outside

    /// Those that can be automated, in its own order.
    @MainActor var parameters: [EffectParameter] { get }
    /// The plugin's own value of a setting, not a place on its travel.
    @MainActor func value(of parameter: UInt64) -> Double?
    @MainActor func setValue(_ value: Double, of parameter: UInt64)
    /// The same just before `process`, on the audio thread.
    func moveParameter(_ parameter: UInt64, to value: Double)
    /// For its window only, when it's moved by `moveParameter`: the sound already has it.
    @MainActor func showValue(_ value: Double, of parameter: UInt64)
    /// `touched` is told each setting changed in the plugin's window. nil: no more.
    @MainActor func watchParameters(_ touched: (@MainActor (UInt64) -> Void)?)
}

extension EffectProcessor {
    @MainActor var parameters: [EffectParameter] { [] }
    @MainActor func value(of parameter: UInt64) -> Double? { nil }
    @MainActor func setValue(_ value: Double, of parameter: UInt64) {}
    func moveParameter(_ parameter: UInt64, to value: Double) {}
    @MainActor func showValue(_ value: Double, of parameter: UInt64) {}
    @MainActor func watchParameters(_ touched: (@MainActor (UInt64) -> Void)?) {}
}

enum EffectError: LocalizedError {
    case noAudioInput, channels(Int), noState, notInstalled(String), cantLoad(String, String)

    var errorDescription: String? {
        switch self {
        case .noAudioInput: "This plugin has no audio input."
        case .channels(let count): "This plugin doesn't take \(count == 1 ? "mono" : count == 2 ? "stereo" : "\(count) channels")."
        case .noState: "The plugin didn't give its settings."
        case .notInstalled(let name): "“\(name)” isn't installed anymore."
        case .cantLoad(let name, let reason): "Can't load “\(name)”. \(reason)"
        }
    }
}
