import AVFoundation
import Observation

/// The effects the sound goes through, after its pitch and gain: what is heard, and what is spotted.
/// Never saved by itself: it's empty at each launch, presets bring chains back.
@MainActor @Observable
final class EffectChain {
    private(set) var slots: [EffectSlot] = []
    /// The audio thread's side.
    @ObservationIgnored let renderer: EffectChainRenderer
    @ObservationIgnored private let playerNode: AVAudioUnitEffect?
    /// The node of the player's engine, see `EffectChainUnit`. The sampler's chains have none.
    var node: AVAudioUnitEffect { playerNode! }
    /// Told when the chain starts or stops being in the way of the sound, so that the player connects it or not.
    @ObservationIgnored var usageChanged: () -> Void = {}
    /// Told when a plugin comes in or goes out.
    @ObservationIgnored var slotsChanged: () -> Void = {}
    /// Told when a plugin can't take the sound's channels, so that the list stops offering it for them.
    @ObservationIgnored var refused: (EffectPlugin, Int) -> Void = { _, _ in }
    /// What the player plays, the plugins are prepared for it.
    @ObservationIgnored private(set) var sampleRate = 48000.0
    @ObservationIgnored private(set) var channels = 2

    /// `hasNode` false: for the sampler, whose renderer runs the effects itself.
    init(hasNode: Bool = true) {
        if hasNode {
            EffectChainUnit.registration
            let node = AVAudioUnitEffect(audioComponentDescription: EffectChainUnit.componentDescription)
            playerNode = node
            renderer = (node.auAudioUnit as! EffectChainUnit).renderer
        } else {
            playerNode = nil
            renderer = EffectChainRenderer()
        }
    }

    /// The player puts the chain in the way of the sound, even when its effects are bypassed.
    var isUsed: Bool { !slots.isEmpty }

    /// At the end of the chain.
    @discardableResult
    func add(_ plugin: EffectPlugin) async throws -> EffectSlot {
        let (processor, plugin) = try await Self.instantiate(plugin)
        let slot = EffectSlot(plugin: plugin, processor: processor)
        prepare(slot)
        change { slots.append(slot) }
        return slot
    }

    /// Replaces the chain. Returns what couldn't be loaded.
    func load(_ effects: [EffectState]) async -> [String] {
        let (loaded, failures) = await Self.slots(of: effects)
        loaded.forEach(prepare)
        let old = slots
        change { slots = loaded }
        old.forEach { $0.close() }
        return failures
    }

    /// New plugins with these settings, outside of the chain, and what couldn't be loaded.
    static func slots(of effects: [EffectState]) async -> ([EffectSlot], [String]) {
        var loaded: [EffectSlot] = []
        var failures: [String] = []
        for effect in effects {
            do {
                let (processor, plugin) = try await instantiate(effect.plugin)
                let slot = EffectSlot(plugin: plugin, processor: processor)
                do { try processor.restore(effect.state) } catch { failures.append("“\(plugin.name)” is back with its own settings: \(error.localizedDescription)") }
                slot.isBypassed = effect.isBypassed
                loaded.append(slot)
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        return (loaded, failures)
    }

    /// Puts these plugins in the chain in place of its own, which are given back as they are, not closed (a tab keeps them),
    /// with their windows closed.
    @discardableResult
    func swap(to newSlots: [EffectSlot]) -> [EffectSlot] {
        let old = slots
        guard old.map(ObjectIdentifier.init) != newSlots.map(ObjectIdentifier.init) else { return [] }
        for slot in old {
            slot.window?.close()
            slot.window = nil
        }
        newSlots.forEach(prepare)
        change { slots = newSlots }
        return old
    }

    func remove(_ slot: EffectSlot) {
        change { slots.removeAll { $0 === slot } }
        slot.close()
    }

    func removeAll() {
        let old = slots
        change { slots = [] }
        old.forEach { $0.close() }
    }

    /// Puts `slot` at `index` of the chain as it is without it.
    func move(_ slot: EffectSlot, to index: Int) {
        guard let from = slots.firstIndex(where: { $0 === slot }) else { return }
        change {
            slots.remove(at: from)
            slots.insert(slot, at: max(0, min(index, slots.count)))
        }
    }

    func setBypassed(_ isBypassed: Bool, for slot: EffectSlot) {
        slot.isBypassed = isBypassed
        rebuild()
    }

    /// When the player connects its engine again, or when a track of the sampler gets a sound with other channels: until the plugins are ready, the sound goes by without them. A mono sound goes through a plugin that only takes
    /// stereo on both sides; a plugin that can't take the channels at all is left out.
    func prepare(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
        // The sampler may be rendering: from here, the audio thread doesn't use them any more.
        renderer.state.withLockUnchecked { $0.pass = nil }
        slots.forEach(prepare)
        rebuild()
    }

    /// From the channels of the sound to the outputs of the interface.
    func route(_ map: ChannelMap) {
        renderer.state.withLockUnchecked { $0.routing = map.gains }
    }

    /// Before playing: what was still sounding, such as a reverb's tail, is forgotten.
    func reset() {
        renderer.state.withLockUnchecked { _ in
            for slot in slots where slot.isActive { slot.processor.reset() }
        }
    }

    /// In seconds: how long the effects can go on sounding after the sound.
    var tail: Double { slots.filter(\.isActive).map(\.processor.tail).max() ?? 0 }

    /// In seconds: how long what comes out of the effects has been silent.
    var quietTime: Double { Double(renderer.quietFrames.load(ordering: .relaxed)) / sampleRate }

    /// Every effect with its settings as they are now.
    func snapshot() throws -> [EffectState] {
        try slots.map { slot in
            do {
                return EffectState(plugin: slot.plugin, isBypassed: slot.isBypassed, state: try slot.processor.state())
            } catch {
                throw EffectError.cantLoad(slot.plugin.name, error.localizedDescription)
            }
        }
    }

    static func instantiate(_ plugin: EffectPlugin) async throws -> (any EffectProcessor, EffectPlugin) {
        do {
            switch plugin.kind {
            case .audioUnit:
                guard let description = plugin.componentDescription,
                      !AVAudioUnitComponentManager.shared().components(matching: description).isEmpty else { throw EffectError.notInstalled(plugin.name) }
                return (try await AudioUnitEffect.make(description), plugin)
            case .vst3(let path, let classID):
                guard FileManager.default.fileExists(atPath: path) else { throw EffectError.notInstalled(plugin.name) }
                let effect = try VST3Effect(path: path, classID: classID)
                // A bundle that wasn't read yet: now its effect is known.
                return (effect, EffectPlugin(kind: .vst3(path: path, classID: effect.plugin.classID), name: effect.plugin.name,
                                             manufacturer: plugin.manufacturer, category: plugin.category))
            }
        } catch let error as EffectError {
            throw error
        } catch {
            throw EffectError.cantLoad(plugin.name, error.localizedDescription)
        }
    }

    private func prepare(_ slot: EffectSlot) {
        slot.problem = nil
        slot.throughStereo = false
        do {
            try slot.processor.prepare(sampleRate: sampleRate, channels: channels, offline: false)
        } catch {
            if channels == 1, (try? slot.processor.prepare(sampleRate: sampleRate, channels: 2, offline: false)) != nil {
                slot.throughStereo = true
            } else {
                slot.problem = "\(error.localizedDescription) It's left out for this sound."
                refused(slot.plugin, channels)
            }
        }
    }

    private func change(_ body: () -> Void) {
        let wasUsed = isUsed
        body()
        rebuild()
        slotsChanged()
        if isUsed != wasUsed { usageChanged() }
    }

    /// Hands the active plugins to the audio thread.
    private func rebuild() {
        let pass = EffectPass(stages: slots.filter(\.isActive).map { EffectStage(processor: $0.processor, throughStereo: $0.throughStereo) }, channels: channels)
        // The old one is let go of here, under the lock: never on the audio thread.
        renderer.state.withLockUnchecked { $0.pass = pass }
    }
}
