import AppKit
import AVFoundation
import Observation

/// The sampler's own engine, beside the main window's player: both can be heard together, on the same output (Settings, "Routing").
/// It starts with the first note, and stops once nothing has been heard for a while.
/// In the plug-in, the DAW renders in its place (`host`): the engine never starts.
@MainActor @Observable
final class SamplerPlayer {
    /// Something is being heard: notes, or what the effects make of the last ones.
    private(set) var isSounding = false
    /// A note is being heard.
    private(set) var hasNotes = false
    private(set) var error: String?
    /// A Host plug-in reads what is played: it's heard in the DAW, not here.
    private(set) var isReceived = false

    /// The listening volume of the main window: the position of its fader (see `ListeningVolume`).
    var volume = ListeningVolume.unity { didSet { renderer.setVolume(Float(ListeningVolume.level(at: volume))) } }

    /// The effects of each track, then the master's, between the AMP block and the fader.
    let effects: [EffectChain]
    @ObservationIgnored let renderer: SamplerRenderer
    /// The last minute that was played.
    @ObservationIgnored let recorder = SamplerRecorder()
    /// The DAW, in the plug-in. nil: the engine.
    @ObservationIgnored let host: SamplerHost?
    @ObservationIgnored private let engine = AVAudioEngine()
    /// nil in the plug-in.
    @ObservationIgnored private let routing: OutputRouting?
    @ObservationIgnored private var node: AVAudioSourceNode?
    /// Follows the notes while the engine runs.
    @ObservationIgnored private var watcher: Task<Void, Never>?

    /// What the modulations move outside of the notes, as the audio thread has it.
    @ObservationIgnored private var wiring: (strips: [SamplerWiring.Strip], plugins: [SamplerWiring.Plugin], sources: [SamplerWiring.Source], data: SamplerWiring)?
    /// What they move in the notes of each track, then of the master, which has none.
    @ObservationIgnored private var trackWirings: [SamplerTrackWiring] = []
    /// The settings of the plugins that move something, by their place in `SamplerInputs`, and whether the mouse does.
    @ObservationIgnored private var polled: [SamplerTarget] = []
    @ObservationIgnored private var usesMouse = false
    /// The settings of the plugins that are moved, as they were before: they go back there once they don't.
    @ObservationIgnored private var restingValues: [SamplerTarget: Double] = [:]
    /// Those that go back, once the audio thread doesn't move them any more.
    @ObservationIgnored private var resting: [(version: Int, restore: () -> Void)] = []

    /// The sounds and the lines the audio thread may be reading, and those that were taken out, with the version of the tracks that doesn't
    /// have them.
    @ObservationIgnored private var sounds: [SampleData?] = []
    @ObservationIgnored private var lines: [(lines: SamplerLines, envs: [Envelope], data: SamplerLineData)?] = Array(repeating: nil, count: SamplerRenderer.trackCount)
    @ObservationIgnored private var portions: [SamplerPortionData?] = Array(repeating: nil, count: SamplerRenderer.trackCount)
    @ObservationIgnored private var lastPortionID = 0
    @ObservationIgnored private var retired: [(object: AnyObject, version: Int)] = []
    @ObservationIgnored private var sampleIDs: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private var lastSampleID = 0
    /// The speakers and where the sources are, as the audio thread has them.
    @ObservationIgnored private var room = SurroundState()
    /// The modulations depend on it: they have to be given again when it changes.
    @ObservationIgnored private(set) var usesRoom = false
    /// The first source of each track in the room.
    @ObservationIgnored private var firstSides: [Int: SurroundSourceID.Side] = [:]
    /// The channels of each track. Without a sound, those that its effects still play.
    @ObservationIgnored private var channels = Array(repeating: SamplerChannels(), count: SamplerRenderer.trackCount)

    /// How long the engine runs in silence, so that the next one is heard at once.
    static let idleTime = Duration.seconds(30)

    /// `routing` nil: a DAW plays it.
    init(routing: OutputRouting?) {
        self.routing = routing
        effects = (0..<SamplerRenderer.stripCount).map { _ in EffectChain(hasNode: false) }
        renderer = SamplerRenderer(effects: effects.map(\.renderer))
        renderer.recorder = recorder
        host = routing == nil ? SamplerHost(renderer: renderer) : nil
        if host != nil {
            watch()
            return
        }
        // Headphones plugged in, another output or rate: the engine has stopped, and starts again with the next note.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // It can also come late, once it runs on the new output.
                if let self, !self.engine.isRunning { self.stop() }
            }
        }
    }

    // MARK: Tracks

    func setTracks(_ tracks: [SamplerTrack], master: SamplerTrack) {
        let hasSolo = tracks.contains(where: \.isSoloed)
        let new = tracks.map(\.sample)
        var oldLines: [SamplerLineData] = []
        var oldWiring: SamplerWiring?
        for (index, track) in tracks.enumerated() {
            let envs = track.envs.map(\.line), isEmpty = track.lines.isEmpty && envs.allSatisfy(\.isEmpty)
            if let old = lines[index] {
                if old.lines == track.lines, old.envs == envs { continue }
                oldLines.append(old.data)
            }
            lines[index] = isEmpty ? nil : (track.lines, envs, SamplerLineData(track.lines, envs: envs))
        }
        var oldPortions: [SamplerPortionData] = []
        for (index, track) in tracks.enumerated() where portions[index]?.portions != track.playedPortions {
            if let old = portions[index] { oldPortions.append(old) }
            lastPortionID += 1
            portions[index] = track.playedPortions.map { SamplerPortionData($0, id: lastPortionID) }
        }
        let patch = SamplerPatch(tracks, room: room), plugins = wire(tracks + [master], patch, oldWiring: &oldWiring), oldTrackWirings = trackWirings
        usesRoom = patch.usesRoom
        firstSides = tracks.reduce(into: [:]) { sides, track in sides[track.id] = track.sample?.sources.first }
        setChannels(tracks)
        polled = []
        usesMouse = patch.extras.joined().contains { $0 == .mouseX || $0 == .mouseY }
        trackWirings = (tracks + [master]).map { track in SamplerTrackWiring(track, patch) { feed($0, on: track.id, plugins) } }
        poll()
        let version = renderer.setTracks(zip(tracks, lines).map { track, lines in
            // Without a sound, its effects may still be heard: its fader counts.
            let level = Self.level(of: track, isHeard: track.isSoloed || !hasSolo), sides = Self.sides(of: track)
            // What another track may move, or follow.
            var result = SamplerRenderer.Track(channels: channels[track.id], level: level, sides: sides, lfos: trackWirings[track.id].reader, volume: track.volume, isMuted: track.isMuted, isSoloed: track.isSoloed)
            guard let sample = track.sample else { return result }
            result = SamplerRenderer.Track(sampleID: id(of: sample), channels: sample.channels,
                                         sampleRate: sample.sampleRate, region: track.region, envelope: track.envelope, tuning: track.tuning.total,
                                         lines: lines?.data.reader ?? .init(), gain: Float(pow(10, track.gain / 20)), level: level, sides: sides, voices: track.voices,
                                         portions: portions[track.id]?.reader ?? .init(), triggersOnRelease: track.triggersOnRelease, grain: track.grain,
                                         lfos: trackWirings[track.id].reader, knobs: track.tuning, volume: track.volume, isMuted: track.isMuted, isSoloed: track.isSoloed, pan: track.pan.position)
            return result
        }, master: SamplerRenderer.Track(level: Self.level(of: master), sides: Self.sides(of: master), lfos: trackWirings[SamplerRenderer.master].reader, volume: master.volume, isMuted: master.isMuted),
        wiring: wiring?.data.reader ?? .init())
        rest(besides: Set(plugins), version: version)
        retired += oldTrackWirings.map { ($0, version) }
        if let oldWiring { retired.append((oldWiring, version)) }
        for sound in sounds.compactMap(\.self) where !new.contains(sound) {
            retired.append((sound, version))
            sampleIDs[ObjectIdentifier(sound)] = nil
        }
        sounds = new
        retired += oldLines.map { ($0, version) } + oldPortions.map { ($0, version) }
        letGoOfSounds()
    }

    /// The effects of a track get all the channels of its sound, which go on meanwhile without them. A plugin that can't take them is left out, and says so.
    private func setChannels(_ tracks: [SamplerTrack]) {
        for track in tracks {
            if let sample = track.sample { channels[track.id] = sample.channels.silent } else if channels[track.id].count == 2 || !isSounding { channels[track.id] = SamplerChannels() }
            let chain = effects[track.id], count = channels[track.id].count
            if chain.channels != count { chain.prepare(sampleRate: chain.sampleRate, channels: count) }
        }
    }

    // MARK: Surround

    /// With other speakers, the notes stop, and the next one is heard on them.
    func setRoom(_ new: SurroundState) {
        let old = room
        room = new
        if new.format != old.format {
            if let host { host.setRoom(new.format) } else { stop() }
            // It gets all of them. A plugin that can't is left out, and says so.
            effects[SamplerRenderer.master].prepare(sampleRate: effects[SamplerRenderer.master].sampleRate, channels: new.format.channelCount)
        }
        let version = renderer.setSources(new.sources), tables = new.drawnTables
        retired += old.drawnTables.filter { !tables.contains($0) }.map { ($0, version) }
        letGoOfSounds()
    }

    /// The speakers aren't all there: they're heard in stereo, on the outputs that are.
    var isFolded: Bool {
        guard room.format != .stereo else { return false }
        return host.map { !Set(room.format.speakers).isSubset(of: $0.currentSpeakers) } ?? routing?.isFoldedDown(room.format) ?? false
    }

    /// With each picture of the panel. While the engine is stopped, the sources go on along their lines on screen.
    func idleSources(_ seconds: Double) {
        if let host { host.idleSources(min(seconds, 0.1)) } else if node == nil, !isBouncing { renderer.idleSources(min(seconds, 0.1)) }
    }

    // MARK: Modulations

    func slot(_ id: UUID, strip: Int) -> EffectSlot? { effects[strip].slots.first { $0.id == id } }

    /// What they move of the strips and of the plugins that are still there. Returns the settings of the plugins among them, in their order. `strips`: the tracks,
    /// then the master.
    private func wire(_ strips: [SamplerTrack], _ patch: SamplerPatch, oldWiring: inout SamplerWiring?) -> [SamplerTarget] {
        var controls: [SamplerWiring.Strip] = [], plugins: [SamplerWiring.Plugin] = [], sources: [SamplerWiring.Source] = [], moved: [SamplerTarget] = []
        for target in patch.targets {
            let routes = patch.routes[target]!
            switch target {
            case .parameter(let parameter, let strip):
                if parameter.isOfStrip { controls.append(.init(routes: routes, strip: strip, parameter: parameter, own: strips[strip].position(of: parameter))) }
            case .lfo: break
            case .source(let parameter, let source): sources.append(.init(routes: routes, source: source.index, parameter: parameter, own: room[source].position(of: parameter)))
            case .plugin(let id, let strip, let parameter):
                guard let slot = slot(id, strip: strip), let travel = slot.parameters.first(where: { $0.id == parameter })?.travel else { continue }
                if restingValues[target] == nil { restingValues[target] = slot.processor.value(of: parameter) }
                plugins.append(.init(routes: routes, strip: strip, processor: ObjectIdentifier(slot.processor), parameter: travel, own: restingValues[target].map(travel.position) ?? 0))
                moved.append(target)
            }
        }
        if controls != wiring?.strips ?? [] || plugins != wiring?.plugins ?? [] || sources != wiring?.sources ?? [] {
            oldWiring = wiring?.data
            wiring = controls.isEmpty && plugins.isEmpty && sources.isEmpty ? nil : (controls, plugins, sources, SamplerWiring(strips: controls, plugins: plugins, sources: sources))
        }
        return moved
    }

    /// Where a setting of a plugin that is moved goes back to, on its travel. nil for one that isn't.
    func restingPosition(of target: SamplerTarget) -> Double? {
        guard case .plugin(let id, let strip, let parameter) = target, let value = restingValues[target] else { return nil }
        return slot(id, strip: strip)?.parameters.first { $0.id == parameter }?.travel.position(of: value)
    }

    /// The settings of a plugin that are moved, where they go back to.
    func restingValues(of slot: UUID) -> [UInt64: Double] {
        restingValues.reduce(into: [:]) { if case .plugin(slot, _, let parameter) = $1.key { $0[parameter] = $1.value } }
    }

    /// How the audio thread reads what isn't an LFO nor an ENV. `plugins`: the settings that are moved.
    private func feed(_ source: SamplerSource, on track: Int, _ plugins: [SamplerTarget]) -> SamplerFeed? {
        switch source {
        case .lfo, .env: nil
        case .remote(let slot, let track): .remote(slot, track: track)
        case .note(.count): .count
        case .note(let source): .note(source)
        case .midi(let source): SamplerInputs.place(of: source).map(SamplerFeed.input) ?? .keyPressure
        case .level(let strip): .level(strip: strip)
        case .amp(let strip): .amp(strip: strip)
        case .mouseX: .input(SamplerInputs.mouseX)
        case .mouseY: .input(SamplerInputs.mouseY)
        case .constant: .constant
        case .setting(.parameter(let parameter, let strip)): parameter.line != nil && strip == track ? .line(parameter) : .setting(parameter, strip: strip)
        case .setting(.lfo(let lfo, let parameter, let strip)): .lfoSetting(lfo, parameter, strip: strip)
        case .setting(.source(let parameter, let source)):
            .source(parameter, heard(source).index, own: room[heard(source)].position(of: parameter))
        case .setting(.plugin(let id, let strip, let parameter)): feed(ofPlugin: .plugin(slot: id, strip: strip, parameter: parameter), plugins)
        }
    }

    /// A whole track may have several: the first one speaks for all.
    private func heard(_ source: SurroundSourceID) -> SurroundSourceID {
        source.side == .mono ? SurroundSourceID(track: source.track, side: firstSides[source.track] ?? .mono) : source
    }

    private func feed(ofPlugin target: SamplerTarget, _ plugins: [SamplerTarget]) -> SamplerFeed? {
        if let place = plugins.firstIndex(of: target) { return .plugin(place) }
        if let place = polled.firstIndex(of: target) { return .input(SamplerInputs.place(ofPlugin: place)) }
        guard polled.count < SamplerInputs.mostPlugins else { return nil }
        polled.append(target)
        return .input(SamplerInputs.place(ofPlugin: polled.count - 1))
    }

    /// Where the mouse and the settings of the plugins that move something are now.
    func poll() {
        if usesMouse {
            let place = NSEvent.mouseLocation
            if let screen = (NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(place) } ?? NSScreen.main)?.frame, screen.width > 0, screen.height > 0 {
                renderer.inputs[SamplerInputs.mouseX] = (place.x - screen.minX) / screen.width
                renderer.inputs[SamplerInputs.mouseY] = (place.y - screen.minY) / screen.height
            }
        }
        for (index, target) in polled.enumerated() {
            guard case .plugin(let id, let strip, let parameter) = target, let slot = slot(id, strip: strip), let value = slot.processor.value(of: parameter),
                  let travel = slot.parameters.first(where: { $0.id == parameter })?.travel else { continue }
            renderer.inputs[SamplerInputs.place(ofPlugin: index)] = travel.position(of: value)
        }
    }

    /// The settings of the plugins that aren't moved any more go back to what they were.
    private func rest(besides moved: Set<SamplerTarget>, version: Int) {
        for (target, value) in restingValues where !moved.contains(target) {
            restingValues[target] = nil
            guard case .plugin(let id, let strip, let parameter) = target, let slot = slot(id, strip: strip) else { continue }
            resting.append((version, { [weak self] in
                // Wired again meanwhile: it goes back there the next time.
                if self?.restingValues[target] != nil { self?.restingValues[target] = value } else { slot.processor.setValue(value, of: parameter) }
            }))
        }
    }

    private static func level(of track: SamplerTrack, isHeard: Bool = true) -> Float {
        isHeard && !track.isMuted ? Float(ListeningVolume.level(at: track.volume)) : 0
    }

    private static func sides(of track: SamplerTrack) -> (Float, Float) {
        let levels = track.pan.levels(channels: 2)
        return (levels[0], levels[1])
    }

    private func id(of sample: SampleData) -> Int {
        if let id = sampleIDs[ObjectIdentifier(sample)] { return id }
        lastSampleID += 1
        sampleIDs[ObjectIdentifier(sample)] = lastSampleID
        return lastSampleID
    }

    /// Those the audio thread doesn't read any more.
    private func letGoOfSounds() {
        // The DAW may render again at any time.
        let isRendering = host != nil || engine.isRunning || isBouncing, taken = isRendering ? renderer.takenVersion : .max, ready = resting.filter { $0.version <= taken }
        resting.removeAll { $0.version <= taken }
        ready.forEach { $0.restore() }
        if isRendering { retired.removeAll { $0.version <= renderer.takenVersion } } else { retired = [] }
    }

    // MARK: Notes

    /// `tracks` has a bit per track, `velocity` is the level of the note. `isAudition`: heard at once, whatever the track waits for.
    func press(_ note: Int, tracks: UInt8, velocity: Float = 1, isAudition: Bool = false) {
        guard tracks != 0, !isBouncing else { return }
        do {
            try start()
        } catch {
            stop()
            self.error = "Can't play: \(error.localizedDescription)"
            return
        }
        error = nil
        renderer.send(.press(note: note, tracks: tracks, velocity: velocity, isAudition: isAudition))
        isSounding = true
        hasNotes = true
    }

    func release(_ note: Int) { if host != nil || engine.isRunning { renderer.send(.release(note: note)) } }
    func releaseAll() {
        host?.releaseKeys()
        if host != nil || engine.isRunning { renderer.send(.releaseAll) }
    }

    /// With each picture. While the engine is stopped, the LFOs go on for what they move on screen. Otherwise they do by themselves.
    func idle(_ seconds: Double) {
        poll()
        if let host { host.idle(min(seconds, 0.1)) } else if node == nil, !isBouncing { renderer.idle(min(seconds, 0.1)) }
    }

    // MARK: DAW

    /// The DAW is about to render at another rate, or on a track with other channels: the effects follow.
    func hostPrepared() {
        guard let host else { return }
        let sampleRate = host.currentRate
        for (strip, chain) in effects.enumerated() {
            let channels = strip == SamplerRenderer.master ? room.format.channelCount : self.channels[strip].count
            if chain.sampleRate != sampleRate || chain.channels != channels { chain.prepare(sampleRate: sampleRate, channels: channels) }
        }
    }

    /// What was still ringing is forgotten.
    func resetEffects() { effects.forEach { $0.reset() } }

    /// Of the master's effects, in frames: those of a track aren't made up for, since the other tracks aren't late.
    var latency: Int { effects[SamplerRenderer.master].slots.filter(\.isActive).reduce(0) { $0 + $1.processor.latency } }

    /// In place of the engine's clock. A stopped DAW still takes what is set.
    private func watchHost(_ host: SamplerHost) {
        host.idle(0)
        let isSounding = renderer.isSounding, hasNotes = renderer.hasNotes
        if hasNotes != self.hasNotes { self.hasNotes = hasNotes }
        if isSounding != self.isSounding { self.isSounding = isSounding }
        letGoOfSounds()
        hostTicked()
    }
    /// Told about 30 times a second.
    @ObservationIgnored var hostTicked: () -> Void = {}

    // MARK: AudioSuite

    /// Pro Tools asks the renderer itself for the sound, at the rate of its session: the engine is stopped until `endBounce`.
    @ObservationIgnored private var isBouncing = false

    func beginBounce(sampleRate: Double, speakers: [Speaker]) {
        stop()
        isBouncing = true
        recorder.setOn(false)
        renderer.setVolume(1)
        renderer.prepare(sampleRate: sampleRate, map: SamplerHost.map(room.format, to: speakers), layout: SurroundLayout(room.format), speakers: room.format.speakers)
        for (strip, chain) in effects.enumerated() {
            chain.prepare(sampleRate: sampleRate, channels: strip == SamplerRenderer.master ? room.format.channelCount : channels[strip].count)
            chain.reset()
        }
    }

    func endBounce() {
        guard isBouncing else { return }
        isBouncing = false
        recorder.setOn(true)
        recorder.rest()
        renderer.forgetEvents()
        renderer.setVolume(Float(ListeningVolume.level(at: volume)))
    }

    // MARK: Engine

    /// The Host plug-ins can read what is played. Not for the tests, nor for the sampler of the plug-in.
    func startLink() {
        guard host == nil, renderer.link == nil, node == nil, let link = SamplerLink() else { return }
        // Those of the last launch are still there.
        for strip in 0..<SamplerRenderer.trackCount { link.setName("", of: strip) }
        renderer.link = SamplerLinkWriter(link)
    }

    /// For the menu of the Host plug-ins.
    func nameLink(_ names: [String], order: [Int]) {
        guard let link = renderer.link else { return }
        link.setOrder(order)
        for (place, name) in names.enumerated() { link.link.setName(name, of: place) }
    }

    /// The output has changed, or its routing: the notes stop, and the next one is heard there.
    func outputChanged() { if node != nil { stop() } }

    private func start() throws {
        guard let routing else { return }
        // macOS can move a running engine to another output by itself, see `PreviewPlayer.keepOutput`.
        let device = routing.deviceID
        if engine.isRunning, device == nil || engine.outputDeviceID == device { return }
        stop()
        if let device, engine.outputDeviceID != device { _ = engine.setOutputDeviceID(device) }
        let output = engine.outputNode.outputFormat(forBus: 0)
        guard output.channelCount > 0, output.sampleRate > 0 else { throw CocoaError(.featureUnsupported) }
        let outputs = Int(output.channelCount)
        renderer.prepare(sampleRate: output.sampleRate, map: routing.channelMap(format: room.format, channels: room.format.channelCount, outputs: outputs), layout: SurroundLayout(room.format), speakers: room.format.speakers)
        for (strip, chain) in effects.enumerated() {
            let channels = strip == SamplerRenderer.master ? room.format.channelCount : self.channels[strip].count
            if chain.sampleRate != output.sampleRate || chain.channels != channels { chain.prepare(sampleRate: output.sampleRate, channels: channels) }
            chain.reset()
        }
        let format = AVAudioFormat.float(sampleRate: output.sampleRate, channels: outputs)
        let node = renderer.makeNode(format: format)
        self.node = node
        engine.attach(node)
        engine.connect(node, to: engine.outputNode, format: format)
        try engine.start()
        watch()
    }

    private func stop() {
        watcher?.cancel()
        watcher = nil
        engine.stop()
        if let node { engine.detach(node) }
        node = nil
        recorder.rest()
        isSounding = false
        hasNotes = false
        isReceived = false
        letGoOfSounds()
    }

    private func watch() {
        watcher = Task { [weak self] in
            var lastSound = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(self?.host == nil ? 20 : 33))
                guard let self, !Task.isCancelled else { return }
                if let host = self.host {
                    self.watchHost(host)
                    continue
                }
                let isSounding = self.renderer.isSounding, hasNotes = self.renderer.hasNotes
                if isSounding { lastSound = .now }
                if hasNotes != self.hasNotes { self.hasNotes = hasNotes }
                if isSounding != self.isSounding { self.isSounding = isSounding }
                let isReceived = self.renderer.link?.isReceived ?? false
                if isReceived != self.isReceived { self.isReceived = isReceived }
                self.letGoOfSounds()
                if lastSound.duration(to: .now) > Self.idleTime { return self.stop() }
            }
        }
    }
}
