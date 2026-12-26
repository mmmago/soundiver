import AppKit
import Synchronization
import os

@MainActor func makePlugin(isOffline: Bool) -> any PluginCore { HostCore() }

/// The Host plug-in: what the sampler of the app plays, on a track of the DAW, through `SamplerLink`.
final class HostCore: PluginCore, @unchecked Sendable {
    @MainActor var callbacks = SDCallbacks()
    @MainActor private let model = HostModel()
    private let reader = SamplerLink().map(SamplerLinkReader.init)
    private let levels = HostLevels()
    private let strip = Atomic<Int>(SamplerRenderer.master)
    private let isOffline = Atomic<Bool>(false)
    /// When the DAW last asked for sound.
    private let lastRender = Atomic<UInt64>(0)
    /// The DAW prepares it on any thread, but not while it renders.
    private let gate = OSAllocatedUnfairLock()
    private var sampleRate = 48000.0

    @MainActor init() {
        model.stripChanged = { [weak self] strip in
            guard let self else { return }
            self.strip.store(strip, ordering: .relaxed)
            callbacks.edited?(callbacks.context)
        }
    }

    func prepare(sampleRate: Double, speakers: [Speaker]) {
        gate.withLock {
            self.sampleRate = sampleRate
            levels.setSpeakers(speakers)
        }
        DispatchQueue.main.async { self.model.speakers = speakers }
    }

    /// A bounce faster than real time can't wait for the app: silence rather than pieces.
    func setOffline(_ isOffline: Bool) { self.isOffline.store(isOffline, ordering: .relaxed) }

    /// On top of what the channels have.
    func render(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, messages: UnsafeBufferPointer<SDMessage>) {
        lastRender.store(SamplerLink.now, ordering: .relaxed)
        guard let reader, !isOffline.load(ordering: .relaxed), gate.lockIfAvailable() else { return }
        defer { gate.unlock() }
        reader.read(strip.load(ordering: .relaxed), into: channels, channels: count, frames: frames, sampleRate: sampleRate) { [levels] in levels.level($0, $1, $2) }
    }

    private var isRunning: Bool { SamplerLink.seconds(from: lastRender.load(ordering: .relaxed), to: SamplerLink.now) < 0.5 }

    func state() -> Data? { try? JSONEncoder().encode(HostState(strip: strip.load(ordering: .relaxed))) }

    func restore(_ data: Data) -> Bool {
        guard let state = try? JSONDecoder().decode(HostState.self, from: data), state.version <= 1 else { return false }
        let strip = min(max(state.strip, 0), SamplerRenderer.master)
        self.strip.store(strip, ordering: .relaxed)
        DispatchQueue.main.async { self.model.strip = strip }
        return true
    }

    @MainActor var viewSize: CGSize { HostView.size }
    @MainActor var leastViewSize: CGSize { HostView.size }

    @MainActor func makeView() -> NSView {
        PluginView(HostView(model: model, levels: levels, peaks: { [reader, model] in reader?.takePeaks(outputs: model.speakers.count) ?? [] }) { [weak self] in
            guard let self else { return }
            model.update(reader, isRunning: isRunning)
        }, size: viewSize, isResizable: false, least: { HostView.size }) { [weak self] size in
            guard let self else { return false }
            return callbacks.resize?(callbacks.context, size.width, size.height) ?? true
        }
    }
}
