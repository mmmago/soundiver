import AVFoundation

/// New instances of the chain's effects, with the same settings, to render a sound before it's spotted.
final class OfflineEffects: @unchecked Sendable {
    /// The longest a tail is rendered, for plugins that say they sound for ever.
    static let longestTail = 30.0

    private let pass: EffectPass
    private let processors: [any EffectProcessor]
    /// In frames, all the effects together.
    let latency: Int
    /// In frames: how long they can go on sounding after the sound.
    let tail: Int

    private init(pass: EffectPass, processors: [any EffectProcessor], latency: Int, tail: Int) {
        self.pass = pass
        self.processors = processors
        self.latency = latency
        self.tail = tail
    }

    /// nil when there is nothing to do. As in the player, a plugin that can't take the channels is left out.
    @MainActor static func make(_ effects: [EffectState], sampleRate: Double, channels: Int) async throws -> OfflineEffects? {
        var stages: [EffectStage] = []
        var processors: [any EffectProcessor] = []
        do {
            for effect in effects where !effect.isBypassed {
                let (processor, plugin) = try await EffectChain.instantiate(effect.plugin)
                processors.append(processor)
                do { try processor.restore(effect.state) } catch { throw EffectError.cantLoad(plugin.name, error.localizedDescription) }
                if (try? processor.prepare(sampleRate: sampleRate, channels: channels, offline: true)) != nil {
                    stages.append(EffectStage(processor: processor, throughStereo: false))
                } else if channels == 1, (try? processor.prepare(sampleRate: sampleRate, channels: 2, offline: true)) != nil {
                    stages.append(EffectStage(processor: processor, throughStereo: true))
                }
            }
        } catch {
            processors.forEach { $0.close() }
            throw error
        }
        guard !stages.isEmpty else {
            processors.forEach { $0.close() }
            return nil
        }
        let used = stages.map(\.processor)
        let tail = min(used.map(\.tail).max() ?? 0, longestTail)
        return OfflineEffects(pass: EffectPass(stages: stages, channels: channels), processors: processors,
                              latency: used.reduce(0) { $0 + $1.latency }, tail: Int((tail * sampleRate).rounded(.up)))
    }

    /// In place.
    func process(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        pass.process(channels, frames: Int(buffer.frameLength))
    }

    @MainActor func close() { processors.forEach { $0.close() } }
}
