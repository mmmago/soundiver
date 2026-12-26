import AVFoundation
import SwiftUI
import Synchronization

@MainActor func makePlugin(isOffline: Bool) -> any PluginCore { SamplerCore(isOffline: isOffline) }

/// The Sampler plug-in: the app's sampler and its window, played by the DAW.
final class SamplerCore: PluginCore, @unchecked Sendable {
    @MainActor var callbacks = SDCallbacks()
    @MainActor let model: AppModel
    /// nil for AudioSuite.
    private let host: SamplerHost?
    private let renderer: SamplerRenderer
    private let sounds = PluginSounds()

    /// What the project has, until all of it is loaded: a project saved meanwhile must not lose it.
    @MainActor private var pending: Data?
    /// The last one asked for: another thread takes it when the main one is busy.
    private let last = Mutex<Data?>(nil)
    /// The sounds that weren't found, by what asked for them: they stay in the project.
    @MainActor private var missing: [UUID: PluginSounds.Sound] = [:]
    @MainActor private var restoring: Task<Void, Never>?
    @MainActor private var lastLatency = 0
    @MainActor private weak var view: PluginView?

    @MainActor init(isOffline: Bool) {
        model = AppModel(routing: isOffline ? OutputRouting(defaults: .soundiver) : nil)
        host = model.sampler.player.host
        renderer = model.sampler.player.renderer
        let sampler = model.sampler
        sampler.takesFiles = { [weak model] in model?.importFiles($0) }
        sampler.edited = { [weak self] in self?.edited() }
        sampler.soundsChanged = { [weak self] in self?.keepSounds() }
        let ticked = sampler.player.hostTicked
        sampler.player.hostTicked = { [weak self] in
            ticked()
            self?.checkLatency()
        }
    }

    @MainActor func close() {
        restoring?.cancel()
        model.sampler.releaseAll()
        for chain in model.sampler.player.effects { chain.removeAll() }
    }

    // MARK: Audio

    func prepare(sampleRate: Double, speakers: [Speaker]) {
        guard let host else { return }
        host.prepare(sampleRate: sampleRate, speakers: speakers)
        // The window and the effects follow. Not waited for: the main thread may be waiting for this one.
        if Thread.isMainThread { MainActor.assumeIsolated { model.sampler.hostPrepared() } } else { DispatchQueue.main.async { self.model.sampler.hostPrepared() } }
    }

    func setOffline(_ isOffline: Bool) { host?.setOffline(isOffline) }

    func reset() {
        host?.reset()
        DispatchQueue.main.async { self.model.sampler.player.resetEffects() }
    }

    func render(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, messages: UnsafeBufferPointer<SDMessage>) {
        if let host {
            messages.withMemoryRebound(to: SamplerHost.Message.self) { host.render(channels, channels: count, frames: frames, messages: $0) }
        } else {
            bounce.render(channels, count: count, frames: frames, renderer)
        }
    }

    @MainActor var latency: Int { model.sampler.player.latency }

    @MainActor private func checkLatency() {
        let latency = latency
        guard latency != lastLatency else { return }
        lastLatency = latency
        callbacks.latencyChanged?(callbacks.context)
    }

    // MARK: AudioSuite

    private let bounce = SamplerBounce()

    @MainActor func beginBounce(sampleRate: Double, speakers: [Speaker]) {
        let sampler = model.sampler
        sampler.releaseAll()
        sampler.player.beginBounce(sampleRate: sampleRate, speakers: speakers)
        renderer.send(.press(note: sampler.lastNote, tracks: sampler.playedTracks, isAudition: true))
    }

    @MainActor func endBounce() { model.sampler.player.endBounce() }

    // MARK: Sounds

    @MainActor func importFile(_ file: URL, start: Double, length: Double, name: String?) {
        var job = model.job(file)
        // Named after its file, a take has its extension too.
        if let name, !name.isEmpty { job.name = name == file.lastPathComponent ? file.deletingPathExtension().lastPathComponent : name }
        if start > 0 || length > 0, let source = try? AVAudioFile(forReading: file) {
            let rate = source.processingFormat.sampleRate, first = Int(start * rate).clamped(0, Int(source.length))
            let last = length > 0 ? min(Int(source.length), first + Int((length * rate).rounded())) : Int(source.length)
            if first < last { job.frames = first..<last }
        }
        model.sampler.load([job], to: model.sampler.selection)
    }

    func importAudio(_ channels: UnsafePointer<UnsafePointer<Float>>, count: Int, frames: Int, sampleRate: Double, speakers: [Speaker]?, name: String) -> Bool {
        let frames = min(frames, Int(SampleData.longest * sampleRate))
        guard frames > 0, count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: sampleRate, channels: count), frameCapacity: AVAudioFrameCount(frames)) else { return false }
        buffer.frameLength = AVAudioFrameCount(frames)
        // Those of Pro Tools are in the order of film: L C R…
        let layout = speakers.flatMap { speakers in ChannelFormat.allCases.first { $0.speakers.count == count && Set($0.speakers) == Set(speakers) } }
        for channel in 0..<count {
            let source = layout.flatMap { layout in speakers?.firstIndex(of: layout.speakers[channel]) } ?? channel
            buffer.floatChannelData![channel].update(from: channels[source], count: frames)
        }
        guard let sample = try? SampleData.fitted(buffer, layout: layout) else { return false }
        DispatchQueue.main.async {
            // The master has none.
            let sampler = self.model.sampler, strip = sampler.track.isMaster ? sampler.freeTracks.first ?? sampler.order[0] : sampler.selection
            sampler.put(sample, named: name, on: strip)
        }
        return true
    }

    /// Asks the DAW for what is selected there. Otherwise, for files.
    @MainActor func chooseSounds() {
        if callbacks.importSelection?(callbacks.context) == true { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.message = "The first sound goes to the selected track, in place of its own. The others go to the free tracks."
        panel.begin { [weak model] response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { model?.importFiles(panel.urls) }
        }
    }

    /// Written as they come: saving a project doesn't wait for them.
    @MainActor private func keepSounds() {
        let tracks = model.sampler.tracks.compactMap { track in track.sample.map { ($0, track.name) } }
        guard !tracks.isEmpty else { return }
        Task.detached(priority: .utility) { [sounds] in for (sample, name) in tracks { _ = sounds.sound(sample, name: name) } }
    }

    // MARK: Project

    @MainActor private func edited() { callbacks.edited?(callbacks.context) }

    func state() -> Data? {
        if Thread.isMainThread { return MainActor.assumeIsolated { currentState() } }
        // It may be waiting for this one: not for ever.
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            _ = self.currentState()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
        return last.withLock(\.self)
    }

    @MainActor private func currentState() -> Data? {
        let sampler = model.sampler
        // Nothing new when a plugin doesn't give its settings: the last ones are better than none.
        guard let data = pending ?? (try? sampler.preset().encoded()).flatMap({ preset in
            try? JSONEncoder().encode(SamplerPluginState(preset: preset, sounds: sampler.order.map { sound(of: sampler.tracks[$0]) },
                                                         selection: sampler.order.firstIndex(of: sampler.selection) ?? SamplerRenderer.master))
        }) else { return last.withLock(\.self) }
        last.withLock { $0 = data }
        return data
    }

    @MainActor private func sound(of track: SamplerTrack) -> PluginSounds.Sound? {
        track.sample.flatMap { sounds.sound($0, name: track.name) } ?? track.loadID.flatMap { missing[$0] }
    }

    func restore(_ data: Data) -> Bool {
        guard let state = try? JSONDecoder().decode(SamplerPluginState.self, from: data), state.version <= SamplerPluginState.latestVersion,
              let preset = try? SamplerPreset.decode(state.preset) else { return false }
        last.withLock { $0 = data }
        if Thread.isMainThread {
            MainActor.assumeIsolated { apply(state, preset, data) }
        } else {
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                self.apply(state, preset, data)
                done.signal()
            }
            _ = done.wait(timeout: .now() + 2)
        }
        return true
    }

    /// The sounds and all that is set at once, so that a bounce that follows has them. The effects come when they can.
    @MainActor private func apply(_ state: SamplerPluginState, _ preset: SamplerPreset, _ data: Data) {
        let sampler = model.sampler
        restoring?.cancel()
        sampler.releaseAll()
        for chain in sampler.player.effects { chain.removeAll() }
        missing = [:]
        var loaded: [Int: (name: String, content: SamplerTrack.Content)] = [:]
        for (place, sound) in state.sounds.enumerated().prefix(SamplerRenderer.trackCount) {
            guard let sound else { continue }
            do { loaded[place] = (sound.name, .ready(try sounds.load(sound))) } catch { loaded[place] = (sound.name, .failed(error.localizedDescription)) }
        }
        sampler.restore(loaded)
        for (place, sound) in state.sounds.enumerated().prefix(SamplerRenderer.trackCount) where sampler.tracks[place].sample == nil {
            if let sound, let id = sampler.tracks[place].loadID { missing[id] = sound }
        }
        sampler.set(preset)
        sampler.selection = state.selection.clamped(0, SamplerRenderer.master)
        sampler.forgetSteps()
        sampler.hostPrepared()
        guard (preset.strips + [preset.master]).contains(where: { $0?.effects.isEmpty == false }) else { return pending = nil }
        pending = data
        restoring = Task {
            let failures = await sampler.load(preset)
            guard !Task.isCancelled else { return }
            sampler.forgetSteps()
            // One that isn't on this Mac stays in the project until something else is changed.
            pending = nil
            if !failures.isEmpty { model.samplerPresetError = failures.joined(separator: "\n") }
        }
    }

    // MARK: Window

    private static let sizeKey = "windowSize"

    @MainActor var leastViewSize: CGSize {
        let sampler = model.sampler, least = SamplerTiling(sampler.layout.arrangement, sampler.moduleState).minimum
        return CGSize(width: max(700, least.width + 20), height: least.height + 20 + SamplerTopBar.height)
    }

    @MainActor var viewSize: CGSize {
        let least = leastViewSize, saved = (UserDefaults.soundiverPlugin.array(forKey: Self.sizeKey) as? [Double]).flatMap { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil }
        let size = view?.bounds.size ?? saved ?? CGSize(width: 1220, height: 834)
        return CGSize(width: max(least.width, size.width), height: max(least.height, size.height))
    }

    @MainActor func makeView() -> NSView {
        let sampler = model.sampler
        let view = PluginView(SamplerPluginView(model: model, isOffline: host == nil, chooseSounds: { [weak self] in self?.chooseSounds() }, leastChanged: { [weak self] in self?.view?.grow() }),
                              size: viewSize, least: { [weak self] in self?.leastViewSize ?? .zero }) { [weak self] size in
            guard let self else { return false }
            UserDefaults.soundiverPlugin.set([size.width, size.height], forKey: Self.sizeKey)
            return callbacks.resize?(callbacks.context, size.width, size.height) ?? true
        }
        self.view = view
        // For the menu of the layout, before the waveform is there.
        sampler.layout.isArranging = false
        return view
    }
}

/// Only what `SDPluginRender` needs for AudioSuite, on Pro Tools' thread.
private final class SamplerBounce: @unchecked Sendable {
    private let list = AudioBufferList.allocate(maximumBuffers: 64)

    deinit { free(list.unsafeMutablePointer) }

    func render(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, _ renderer: SamplerRenderer) {
        list.unsafeMutablePointer.pointee.mNumberBuffers = UInt32(min(count, 64))
        for channel in 0..<min(count, 64) { list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * MemoryLayout<Float>.stride), mData: channels[channel]) }
        renderer.render(frames, list)
    }
}
