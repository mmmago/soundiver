import AppKit
import AVFoundation
import SoundiverKit

/// Audio Units are the Mac's: those of a preset made there are said to be missing.
final class AudioUnitEffect: EffectProcessor {
    @MainActor static func make(_ description: AudioComponentDescription) async throws -> AudioUnitEffect {
        throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "Audio Units only work on the Mac."])
    }
    @MainActor func prepare(sampleRate: Double, channels: Int, offline: Bool) throws {}
    func process(_ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {}
    @MainActor func reset() {}
    @MainActor var latency: Int { 0 }
    @MainActor var tail: Double { 0 }
    @MainActor func state() throws -> Data { throw EffectError.noState }
    @MainActor func restore(_ state: Data) throws {}
    @MainActor func close() {}
    @MainActor func requestView() async -> (view: NSView, controller: NSViewController?)? { nil }
}
