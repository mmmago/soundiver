import Accelerate
import AVFoundation
import Synchronization

/// The audio thread's side of the sampler: plays the notes asked for with the tracks as they are set, each through its effects, its fader and
/// its pan, mixes them on the master, which has the same, and sends it to the outputs. The main thread gives it the tracks (`setTracks`) and the notes (`send`), and it never waits for the main thread nor allocates.
final class SamplerRenderer: @unchecked Sendable {
    static let trackCount = 8
    /// The master's place, after the tracks: it only has effects, a fader and a pan.
    static let master = trackCount
    static let stripCount = trackCount + 1
    /// The key that plays the sounds at their own pitch: C3.
    static let rootNote = 60
    private static let keyCount = 128
    /// The most notes at once on a track, and the room it has: those that leave their place to others fade meanwhile.
    static let mostVoices = 128
    private static let voicesPerTrack = mostVoices + 16
    private static let voiceCount = trackCount * voicesPerTrack
    private static let blockSize = 512
    /// While an LFO moves a fader or a plugin, which go from one value to the next in a block. And while one moves a loop.
    private static let movedBlockSize = 128, movedLoopSize = 32
    private static let queueSize = 256
    private static let mostOutputs = 64
    /// Of all the notes together: each has its share of them, and always a few.
    private static let mostGrains = 512, fewestGrains = 6

    /// A track as the audio thread needs it: only plain values and pointers. Whoever sets it keeps the sound alive, see `takenVersion`.
    struct Track {
        /// Another one for each sound. 0 without any.
        var sampleID = 0
        /// Its sound's. Without any, those of what its effects still play.
        var channels = SamplerChannels()
        var sampleRate = 48000.0
        var region = SampleRegion(frames: 0)
        var envelope = SamplerEnvelope()
        /// In semitones.
        var tuning = 0.0
        /// Kept alive as the sound is.
        var lines = SamplerLineData.Reader()
        var gain: Float = 1
        /// The fader's, 0 when it's muted.
        var level: Float = 1
        /// The pan's level of each side.
        var sides: (Float, Float) = (1, 1)
        /// The most notes at once: one more takes the place of the oldest.
        var voices = 32
        /// One of them for each note, by chance, in place of what is from S to E. Kept alive too.
        var portions = SamplerPortionData.Reader()
        /// Its notes start when the keys go up.
        var triggersOnRelease = false
        var grain = SamplerGrain()
        /// How the LFOs are set, what is modulated, and what that needs to know of the controls: each knob of the tuning, and the fader's place. Kept alive too.
        var lfos = SamplerTrackWiring.Reader()
        var knobs = SamplerTuning()
        var volume = ListeningVolume.unity
        var isMuted = false
        var isSoloed = false
        /// From -1 to 1. It moves a mono source along the room; `sides` is for the others.
        var pan = 0.0

        /// The level of each channel after the effects.
        fileprivate var levels: SIMD8<Float> { channels.levels(level, sides) }
    }

    enum Event {
        /// On the tracks whose bits are set. `velocity`: the level of the note, 1 being the sound's own. `isAudition`: heard at once, also on the tracks that wait for the key to go up.
        case press(note: Int, tracks: UInt8, velocity: Float = 1, isAudition: Bool = false)
        case release(note: Int)
        case releaseAll
    }

    /// The tracks', then the master's.
    let outputs = (0..<stripCount).map { _ in SamplerTrackOutput() }
    /// The master's level once more, for the meter of the main window: each meter takes the peaks for itself.
    /// Folded to stereo when it has more channels.
    let mainWindowOutput = SamplerTrackOutput()
    /// The same for the speakers of the surround panel.
    let roomOutput = SamplerTrackOutput()
    /// Where each source is along its line, for the panel.
    let clocks = SurroundClocks()
    /// Where the LFOs, and what else moves the controls, have been, for the controls that follow them.
    let trace = SamplerLFOTrace()
    /// What moves them from outside.
    let inputs = SamplerInputs()
    /// The effects of each track, then the master's.
    private let effects: [EffectChainRenderer]
    /// Where the Host plug-ins read what is heard. Set before rendering starts.
    var link: SamplerLinkWriter?
    /// Keeps the last minute. Set before rendering starts too.
    var recorder: SamplerRecorder?
    /// Where the tracks are added: the mix, or each in its own buffers while a Host reads one of them.
    private var bed: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private let stem: UnsafeMutablePointer<UnsafeMutablePointer<Float>>

    /// Written by the main thread and read by the audio thread, which only takes the lock when it's free.
    private let lock = Mutex(0)
    private let pending: UnsafeMutablePointer<Track>
    private var pendingWiring = SamplerWiring.Reader()
    private let pendingMovers: UnsafeMutablePointer<SurroundMover>
    private let taken = Atomic<Int>(0)
    private let events: UnsafeMutablePointer<Event>
    private let written = Atomic<Int>(0), read = Atomic<Int>(0)
    private let sounding = Atomic<Int>(0)
    /// No note, but effects that are still heard.
    private let ringing = Atomic<Bool>(false)
    private let listening = Atomic<UInt32>(Float(1).bitPattern)

    /// The audio thread's own.
    private let tracks: UnsafeMutablePointer<Track>
    private var wiring = SamplerWiring.Reader()
    /// The tracks with what the LFOs make of them.
    private let movedTracks: UnsafeMutablePointer<Track>
    private let lfos: UnsafeMutablePointer<TrackLFOs>
    private let voices: UnsafeMutablePointer<SamplerVoice>
    /// Which of its portions each track plays next.
    private let draws: UnsafeMutablePointer<SamplerPortionDraw>
    /// The keys that are down on each track that waits for them to go up: how hard they were hit, or -1. And how many there are.
    private let armed: UnsafeMutablePointer<Float>
    private var armedCount = 0
    /// How loud each track and the master are, before their effects and after their fader: up at once, down little by little.
    private let loudness: UnsafeMutablePointer<(amp: Float, mix: Float)>
    /// The gain, and the level of each channel, that each track and the master had at the end of the last block. nil when it was silent: the
    /// next note starts right at its own.
    private let lastGains: UnsafeMutablePointer<(gain: Float, levels: SIMD8<Float>)?>
    /// The buffers of the track that is worked out, then of the master, as the effects take them: one for each channel there can be. The track uses `SamplerChannels.count`
    /// of them, the master `layout.count`.
    private let trackBuffers: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, mix: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    /// The speakers of the sampler's output.
    private var layout = SurroundLayout(.stereo)
    /// Where the sources of the tracks go (`SurroundSourceID.index`), and how far they are.
    private let movers: UnsafeMutablePointer<SurroundMover>
    private let moverClocks: UnsafeMutablePointer<SurroundMover.Clock>
    private var movesSources = false
    /// The same with what the modulations make of them.
    private let movedMovers: UnsafeMutablePointer<SurroundMover>
    private var heardMovers: UnsafeMutablePointer<SurroundMover> { wiring.sources.isEmpty ? movers : movedMovers }
    /// Where they bring each setting of each source, on its travel: NaN when they don't.
    private let movedPlaces: UnsafeMutablePointer<Double>
    /// The panel hasn't been told that nothing is moved any more.
    private var hasShownPlaces = false
    /// The level of each speaker at the end of the last block, for each channel of each track. A mono one only has the first. nil when it was silent.
    private let lastSpeakers: UnsafeMutablePointer<SIMD8<Float>?>
    /// What each of them sends to the LFE.
    private let sends: UnsafeMutablePointer<SurroundSend>
    private var lastMaster: SIMD8<Float>?
    /// How long the master has been silent, in frames, and whether an effect was in the way of the sound in the last render.
    private var quietFrames = 0
    private var hasEffects = false
    /// How much of each channel goes to each output: `SurroundLayout.mostChannels` for each.
    private let routing: UnsafeMutablePointer<Float>
    private var routedOutputs = 0
    private var sampleRate = 48000.0
    private var version = 0
    private var order = 0
    /// How long it has been rendering, in frames.
    private var clock = 0
    /// Since the last step of the trace.
    private var untracedFrames = 0
    private var lastVolume: Float = 1

    /// The slots of a track, for what isn't in its notes.
    private struct TrackLFOs {
        /// They run without any note, and start again with each one.
        var state = SamplerLFOState()
        /// The same without starting again: what a note reads of them as it starts.
        var free = SamplerLFOState()
        /// The last note's. nil before the first one.
        var speed: Double?
        /// How long the portion it plays is, in frames of the sound. nil: from S to E.
        var length: Int?
        /// Where the ENVs were and are at the end of the last block and of this one: at the last note pressed, of those that play.
        var envs = (from: SIMD8<Double>(repeating: 0.5), to: SIMD8<Double>(repeating: 0.5))
        /// All that the last note read as it started.
        var first = SamplerLFOState()
        /// The last key pressed, when, and how many there were.
        var lastKey: Int?, lastPress = 0, notes = 0
        /// A note was played, and since then something has always been heard. Nothing is any more: they stay where they are until the next
        /// note, wherever it is, or what they had silenced would be heard again.
        var hasENVs = false, areENVsOver = false
    }

    /// `effects`: those of each track, then the master's.
    init(effects: [EffectChainRenderer] = (0..<stripCount).map { _ in EffectChainRenderer() }) {
        self.effects = effects
        func make<Value>(_ count: Int, _ value: Value) -> UnsafeMutablePointer<Value> {
            let pointer = UnsafeMutablePointer<Value>.allocate(capacity: count)
            pointer.initialize(repeating: value, count: count)
            return pointer
        }
        pending = make(Self.stripCount, Track())
        tracks = make(Self.stripCount, Track())
        movedTracks = make(Self.stripCount, Track())
        lfos = make(Self.trackCount, TrackLFOs())
        events = make(Self.queueSize, .releaseAll)
        voices = make(Self.voiceCount, SamplerVoice())
        draws = make(Self.trackCount, SamplerPortionDraw())
        for track in 0..<Self.trackCount { draws[track] = SamplerPortionDraw(seed: .random(in: 1 ... .max)) }
        armed = make(Self.trackCount * Self.keyCount, -1)
        lastGains = make(Self.stripCount, nil)
        loudness = make(Self.stripCount, (0, 0))
        func buffers() -> UnsafeMutablePointer<UnsafeMutablePointer<Float>> {
            let buffers = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: SurroundLayout.mostChannels)
            for channel in 0..<SurroundLayout.mostChannels { (buffers + channel).initialize(to: make(Self.blockSize, 0)) }
            return buffers
        }
        trackBuffers = buffers()
        mix = buffers()
        stem = buffers()
        bed = mix
        routing = make(Self.mostOutputs * SurroundLayout.mostChannels, 0)
        pendingMovers = make(SurroundSourceID.count, SurroundMover())
        movers = make(SurroundSourceID.count, SurroundMover())
        movedMovers = make(SurroundSourceID.count, SurroundMover())
        movedPlaces = make(SurroundSourceID.count * SurroundParameter.count, .nan)
        moverClocks = make(SurroundSourceID.count, SurroundMover.Clock())
        lastSpeakers = make(SurroundLayout.mostChannels * Self.trackCount, nil)
        sends = make(SurroundLayout.mostChannels * Self.trackCount, SurroundSend())
        for id in SurroundSourceID.all { (pendingMovers[id.index], movers[id.index]) = (SurroundMover(SurroundSource(id.side)), SurroundMover(SurroundSource(id.side))) }
        // Made now, not on the audio thread.
        _ = SincTable.shared
        SurroundMover.prepareLines()
    }

    deinit {
        for channel in 0..<SurroundLayout.mostChannels {
            trackBuffers[channel].deallocate()
            mix[channel].deallocate()
            stem[channel].deallocate()
        }
        trackBuffers.deallocate()
        mix.deallocate()
        stem.deallocate()
        pendingMovers.deallocate()
        movers.deallocate()
        movedMovers.deallocate()
        movedPlaces.deallocate()
        moverClocks.deallocate()
        lastSpeakers.deallocate()
        sends.deallocate()
        pending.deallocate()
        tracks.deallocate()
        movedTracks.deallocate()
        lfos.deallocate()
        events.deallocate()
        voices.deallocate()
        draws.deallocate()
        armed.deallocate()
        lastGains.deallocate()
        loudness.deallocate()
        routing.deallocate()
    }

    // MARK: Main thread

    /// The version of what was set: once `takenVersion` has reached it, nothing reads the sounds, the lines and the wiring that were
    /// taken out any more.
    func setTracks(_ new: [Track], master: Track = Track(), wiring: SamplerWiring.Reader = .init()) -> Int {
        lock.withLock { version in
            for (index, track) in new.prefix(Self.trackCount).enumerated() { pending[index] = track }
            pending[Self.master] = master
            pendingWiring = wiring
            version += 1
            return version
        }
    }

    /// Where the sources go, one for each `SurroundSourceID`. The version is that of the tracks: the lines that were drawn are kept alive in the same way.
    func setSources(_ new: [SurroundSource]) -> Int {
        lock.withLock { version in
            for (index, source) in new.prefix(SurroundSourceID.count).enumerated() { pendingMovers[index] = SurroundMover(source) }
            version += 1
            return version
        }
    }

    var takenVersion: Int { taken.load(ordering: .acquiring) }

    /// Dropped when the audio thread hasn't read the last 256.
    func send(_ event: Event) {
        let next = written.load(ordering: .relaxed)
        guard next - read.load(ordering: .acquiring) < Self.queueSize else { return }
        events[next % Self.queueSize] = event
        written.store(next + 1, ordering: .releasing)
    }

    /// Something is being heard: notes, or what the effects make of the last ones.
    var isSounding: Bool { hasNotes || ringing.load(ordering: .acquiring) }

    /// A note is being heard, or is about to be.
    var hasNotes: Bool { sounding.load(ordering: .acquiring) > 0 || read.load(ordering: .acquiring) != written.load(ordering: .relaxed) }

    /// The listening volume, 1 being 0 dB. Not in the meters.
    func setVolume(_ level: Float) { listening.store(level.bitPattern, ordering: .relaxed) }

    /// Before rendering starts, never during: the notes that were playing are forgotten. `map` goes from the channels of `layout` to the outputs.
    /// `speakers`: those of `layout`, for the Host plug-ins.
    func prepare(sampleRate: Double, map: ChannelMap, layout: SurroundLayout = SurroundLayout(.stereo), speakers: [Speaker] = [.left, .right]) {
        self.sampleRate = sampleRate
        self.layout = layout
        link?.prepare(sampleRate: sampleRate, speakers: speakers)
        recorder?.prepare(sampleRate: sampleRate, speakers: speakers)
        routedOutputs = min(Self.mostOutputs, map.gains.count)
        for output in 0..<routedOutputs {
            for channel in 0..<SurroundLayout.mostChannels { routing[output * SurroundLayout.mostChannels + channel] = map.gains[output].indices.contains(channel) ? map.gains[output][channel] : 0 }
        }
        for index in 0..<Self.voiceCount { voices[index].isActive = false }
        disarm()
        read.store(written.load(ordering: .relaxed), ordering: .releasing)
        sounding.store(0, ordering: .releasing)
        ringing.store(false, ordering: .releasing)
        quietFrames = 0
        for output in outputs {
            output.setPlayhead(nil)
            output.setPlayheadCount(0)
            output.setGrainCount(0)
        }
        lock.withLock { version in
            takePending(version)
            taken.store(version, ordering: .releasing)
        }
        for index in 0..<Self.stripCount { (lastGains[index], loudness[index]) = (nil, (0, 0)) }
        for channel in 0..<SurroundLayout.mostChannels * Self.trackCount { (lastSpeakers[channel], sends[channel]) = (nil, SurroundSend()) }
        lastMaster = nil
        // The LFOs go on.
        forgetENVs()
        trace.prepare(sampleRate: sampleRate)
    }

    /// The LFOs go on for this long without the engine, so that what they move on screen does too: in place of the audio thread, never while it
    /// renders.
    func idle(_ seconds: Double) {
        lock.withLock { version in
            takePending(version)
            taken.store(version, ordering: .releasing)
        }
        forgetENVs()
        for strip in 0..<Self.stripCount { loudness[strip] = (0, 0) }
        advanceLFOs(Int(seconds * sampleRate))
        for track in 0..<Self.trackCount { showLFOs(track, at: nil) }
    }

    /// Under the lock.
    private func takePending(_ version: Int) {
        tracks.update(from: pending, count: Self.stripCount)
        wiring = pendingWiring
        movers.update(from: pendingMovers, count: SurroundSourceID.count)
        movesSources = false
        for index in 0..<SurroundSourceID.count where movers[index].isMoving { movesSources = true }
        for wire in wiring.sources where wire.control == .line { movesSources = true }
        moveSources()
        self.version = version
    }

    /// The sources go on along their lines for this long without the engine, for the panel: as `idle` does for the LFOs.
    func idleSources(_ seconds: Double) {
        lock.withLock { version in
            takePending(version)
            taken.store(version, ordering: .releasing)
        }
        // `idle` moves what moves them.
        advanceSources(seconds)
        showSources()
    }

    private func advanceSources(_ seconds: Double) {
        guard movesSources else { return }
        let movers = heardMovers
        for index in 0..<SurroundSourceID.count where movers[index].isMoving { movers[index].advance(&moverClocks[index], by: seconds) }
    }

    /// What the modulations make of the sources.
    private func moveSources() {
        guard !wiring.sources.isEmpty else { return }
        movedMovers.update(from: movers, count: SurroundSourceID.count)
        for index in 0..<SurroundSourceID.count * SurroundParameter.count { movedPlaces[index] = .nan }
        for wire in wiring.sources {
            guard let value = value(wire) else { continue }
            movedMovers[wire.strip].move(wire.control, to: value)
            movedPlaces[wire.strip * SurroundParameter.count + wire.control.rawValue] = value
        }
    }

    private func showSources() {
        for index in 0..<SurroundSourceID.count { clocks[index] = moverClocks[index] }
        let isMoved = !wiring.sources.isEmpty
        guard isMoved || hasShownPlaces else { return }
        for index in 0..<SurroundSourceID.count {
            for parameter in 0..<SurroundParameter.count { clocks[index, parameter] = isMoved ? movedPlaces[index * SurroundParameter.count + parameter] : .nan }
        }
        hasShownPlaces = isMoved
    }

    private func forgetENVs() {
        for index in 0..<Self.trackCount {
            lfos[index].hasENVs = false
            lfos[index].state.follow(nil)
            lfos[index].free.follow(nil)
        }
    }

    /// Made here, outside of the main actor: its block runs on the audio thread.
    func makeNode(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { [self] _, _, frames, output in
            render(Int(frames), UnsafeMutableAudioBufferListPointer(output))
            return noErr
        }
    }

    // MARK: Audio thread

    func render(_ frames: Int, _ output: UnsafeMutableAudioBufferListPointer) {
        catchUp()
        hasEffects = false
        link?.begin()
        var start = 0, isMoved = !wiring.isEmpty || movesSources
        for index in 0..<Self.trackCount where tracks[index].lfos.usesOthers { isMoved = true }
        while start < frames {
            let count = min(!isMoved ? Self.blockSize : Self.movedBlockSize, frames - start)
            renderBlock(count)
            route(count, to: output, from: start)
            link?.advance(count)
            start += count
            clock += count
        }
        link?.end(frames)
        publish()
        // By now, the notes of the sounds that were taken out are over.
        taken.store(version, ordering: .releasing)
    }

    /// What the main thread has set, then its notes: they may be for a sound that has just been set. A DAW's notes come after, or the "release all" of a project that opens would end the first ones.
    /// `waits`: for a bounce, where nothing may come late.
    func catchUp(waits: Bool = false) {
        if waits {
            lock.withLock { version in if version != self.version { takePending(version) } }
        } else {
            let hasTracks: Void? = lock.withLockIfAvailable { version in if version != self.version { takePending(version) } }
            if hasTracks == nil { return }
        }
        readEvents()
    }

    private func readEvents() {
        let end = written.load(ordering: .acquiring)
        var next = read.load(ordering: .relaxed)
        guard next != end else { return }
        while next != end {
            play(events[next % Self.queueSize])
            next += 1
        }
        sounding.store(1, ordering: .releasing)
        read.store(next, ordering: .releasing)
    }

    private func play(_ event: Event) {
        switch event {
        case .press(let note, let mask, let velocity, let isAudition):
            for track in 0..<Self.trackCount where mask & (1 << track) != 0 && tracks[track].sampleID != 0 {
                if tracks[track].triggersOnRelease, !isAudition { arm(note, velocity: velocity, on: track) } else { press(note, velocity: velocity, on: track) }
            }
        case .release(let note):
            for index in 0..<Self.voiceCount where voices[index].isActive && voices[index].note == note { voices[index].release() }
            trigger(note)
        case .releaseAll:
            disarm()
            for index in 0..<Self.voiceCount where voices[index].isActive { voices[index].release() }
        }
    }

    /// A note of the DAW, on the audio thread between two `render`: heard from the first frame of the next one, without going through the main thread.
    func playNow(_ event: Event) {
        play(event)
        sounding.store(1, ordering: .releasing)
    }

    /// Nothing renders: what was asked for meanwhile isn't heard later. In place of the audio thread, as `idle`.
    func forgetEvents() {
        read.store(written.load(ordering: .relaxed), ordering: .releasing)
        for index in 0..<Self.voiceCount { voices[index].isActive = false }
        disarm()
        sounding.store(0, ordering: .releasing)
        ringing.store(false, ordering: .releasing)
    }

    // MARK: Notes that start when the key goes up

    private func arm(_ note: Int, velocity: Float, on track: Int) {
        guard (0..<Self.keyCount).contains(note) else { return }
        let place = track * Self.keyCount + note
        if armed[place] < 0 { armedCount += 1 }
        armed[place] = max(0, velocity)
    }

    private func trigger(_ note: Int) {
        guard armedCount > 0, (0..<Self.keyCount).contains(note) else { return }
        for track in 0..<Self.trackCount {
            let place = track * Self.keyCount + note, velocity = armed[place]
            guard velocity >= 0 else { continue }
            armed[place] = -1
            armedCount -= 1
            // Not when the track no longer waits for it, or has no sound any more.
            if tracks[track].triggersOnRelease, tracks[track].sampleID != 0 { press(note, velocity: velocity, on: track, isOnRelease: true) }
        }
    }

    /// The keys that are down are forgotten: nothing starts when they go up.
    private func disarm() {
        guard armedCount > 0 else { return }
        for place in 0..<Self.trackCount * Self.keyCount { armed[place] = -1 }
        armedCount = 0
    }

    /// The places of the notes of a track.
    private func places(_ track: Int) -> Range<Int> { track * Self.voicesPerTrack..<(track + 1) * Self.voicesPerTrack }

    private func press(_ note: Int, velocity: Float, on index: Int, isOnRelease: Bool = false) {
        for track in 0..<Self.trackCount where lfos[track].areENVsOver {
            (lfos[track].hasENVs, lfos[track].areENVsOver) = (false, false)
            lfos[track].state.follow(nil)
            lfos[track].free.follow(nil)
        }
        let track = tracks[index], places = places(index)
        order += 1
        for source in index * SurroundSourceID.Side.count..<(index + 1) * SurroundSourceID.Side.count {
            if heardMovers[source].startsWithNotes { moverClocks[source] = SurroundMover.Clock() }
        }
        let pressed = SamplerNote(key: note, order: order, index: lfos[index].notes, velocity: velocity, previous: lfos[index].lastKey,
                                  pace: lfos[index].lastKey == nil ? .infinity : Double(clock - lfos[index].lastPress) / sampleRate, isOnRelease: isOnRelease)
        (lfos[index].lastKey, lfos[index].lastPress, lfos[index].notes) = (note, clock, lfos[index].notes + 1)
        // What it only reads as it starts, at the start of the ENVs.
        var first = lfos[index].free
        first.follow(track.lines.envs(at: Double(track.region.start)))
        for (place, feed) in track.lfos.feeds.enumerated() where feed.isOfNotes { first[SamplerSource.fixedCount + place] = pressed.firstValue(of: feed, track) }
        let mostVoices = first.value(of: .voices, track.lfos).map { SamplerTrack.voiceChoices[SamplerParameter.choice($0, of: SamplerTrack.voiceChoices.count)] } ?? track.voices
        var count = 0, isSilent = true
        for voice in places where voices[voice].isActive { isSilent = false }
        for voice in places where voices[voice].isActive && voices[voice].ending == nil {
            // The same key again: the last one doesn't go on under it.
            if voices[voice].note == note { voices[voice].release() }
            count += 1
        }
        // The oldest leave their places, those of released keys first.
        while count >= max(1, mostVoices) {
            var oldest: Int?
            for voice in places where voices[voice].isActive && voices[voice].ending == nil {
                guard let other = oldest else { oldest = voice; continue }
                let isReleased = voices[voice].released != nil, isOtherReleased = voices[other].released != nil
                if isReleased == isOtherReleased ? voices[voice].order < voices[other].order : isReleased { oldest = voice }
            }
            guard let oldest else { break }
            voices[oldest].leave()
            count -= 1
        }
        // A free place, or else the oldest one's.
        var chosen = places.lowerBound
        for voice in places {
            if !voices[voice].isActive { chosen = voice; break }
            if voices[voice].order < voices[chosen].order { chosen = voice }
        }
        let edges = edges(of: track, first), portion = track.portions.count > 0 ? draws[index].next(track.portions, in: edges ?? track.region) : nil
        lfos[index].length = portion?.count
        // The ENVs are the last note's, as what else is in its notes: they go to its start, at once when nothing is heard.
        lfos[index].first = first
        if isSilent {
            for (place, feed) in track.lfos.feeds.enumerated() where feed.isOfNotes { lfos[index].state[SamplerSource.fixedCount + place] = first[SamplerSource.fixedCount + place] }
        }
        if isSilent || !lfos[index].hasENVs {
            let envs = track.lines.envs(at: Double(portion?.lowerBound ?? (edges ?? track.region).start))
            lfos[index].envs = (envs, envs)
        }
        lfos[index].hasENVs = true
        lfos[index].state.follow(lfos[index].envs.to)
        lfos[index].free.follow(lfos[index].envs.to)
        voices[chosen] = SamplerVoice(pressed, track: track, edges: edges, portion: portion, envs: lfos[index].envs.to, shared: lfos[index].state)
        // Even without any: one may be wired while the note plays.
        lfos[index].state.restart(track.lfos, track.lfos.used, jumps: isSilent)
        lfos[index].speed = SamplerVoice.speed(ofNote: note, tuning: track.tuning, track: track, sampleRate: sampleRate)
    }

    /// S, E and the fades for a note that starts now, when an LFO moves them.
    private func edges(of track: Track, _ lfos: SamplerLFOState) -> SampleRegion? {
        guard track.lfos.moves(SamplerTrackWiring.edges) else { return nil }
        var region = track.region
        if let value = lfos.value(of: .end, track.lfos) { region.moveEnd(to: Int(value * Double(region.frames))) }
        if let value = lfos.value(of: .start, track.lfos) { region.moveStart(to: Int(value * Double(region.frames))) }
        if let value = lfos.value(of: .fadeIn, track.lfos) { region.setFadeIn(Int(value * Double(region.length))) }
        if let value = lfos.value(of: .fadeOut, track.lfos) { region.setFadeOut(Int(value * Double(region.length))) }
        return region
    }

    /// Where a control outside of the notes goes: the mean of what moves it. nil when none of it runs, as ENVs that no note has started.
    private func value<Control>(_ wire: SamplerWiring.Wire<Control>) -> Double? {
        var sum = 0.0, count = 0.0
        for route in wire.routes where lfos[route.track].state.isRunning(route.slot, tracks[route.track].lfos) {
            sum += route.value(lfos[route.track].state[route.slot], own: wire.own)
            count += 1
        }
        return count > 0 ? sum / count : nil
    }

    /// What a source is at now, for the track itself. nil: it stays where it is.
    private func value(of feed: SamplerFeed, on index: Int, owner: Int?) -> Double? {
        switch feed {
        case .note, .line, .keyPressure: return owner.flatMap { voices[$0].value(of: feed, tracks[index], inputs) }
        case .count:
            var count = 0.0
            for voice in places(index) where voices[voice].isActive && voices[voice].ending == nil { count += 1 }
            return min(1, count / SamplerNoteSource.mostNotes)
        case .input(let place): return inputs[place]
        case .level(let strip): return Self.position(ofLoudness: loudness[strip].mix)
        case .amp(let strip): return Self.position(ofLoudness: loudness[strip].amp)
        case .remote(let slot, let track): return slot < SamplerLFO.count ? lfos[track].state[slot] : lfos[track].envs.to[slot - SamplerLFO.count]
        case .setting(let parameter, let strip):
            let wires = tracks[strip].lfos
            if parameter.isOfStrip {
                for wire in wiring.strips where wire.strip == strip && wire.control == parameter { return value(wire) ?? wires.own(parameter) }
                return wires.own(parameter)
            }
            if parameter.line != nil, let owner = self.owner(strip) { return voices[owner].value(of: .line(parameter), tracks[strip], inputs) }
            return wires.value(of: parameter, lfos[strip].state) ?? wires.own(parameter)
        case .lfoSetting(let lfo, let parameter, let strip):
            guard let place = parameter.placeInLFO else { return nil }
            return tracks[strip].lfos.value(ofLFO: lfo, place, lfos[strip].state) ?? tracks[strip].lfos.own(ofLFO: lfo, place)
        case .plugin(let place):
            guard wiring.plugins.indices.contains(place) else { return nil }
            return value(wiring.plugins[place]) ?? wiring.plugins[place].own
        case .source(let parameter, let source, let own):
            for wire in wiring.sources where wire.strip == source && wire.control == parameter { return value(wire) ?? own }
            return own
        case .constant: return 1
        }
    }

    /// From -48 to 0 dB.
    private static func position(ofLoudness level: Float) -> Double { level > 0 ? (Double(20 * log10(level)) / 48 + 1).clamped(0, 1) : 0 }

    /// The slots of a track after its LFOs and its ENVs, this many frames later.
    private func feed(_ index: Int, _ frames: Int) {
        let feeds = tracks[index].lfos.feeds
        guard !feeds.isEmpty else { return }
        let owner = lfos[index].hasENVs ? owner(index) : nil
        for (place, feed) in feeds.enumerated() {
            guard let value = value(of: feed, on: index, owner: owner) else { continue }
            let slot = SamplerSource.fixedCount + place
            lfos[index].state.move(slot, to: value, frames, isSmoothed: feed.isSmoothed)
            if !feed.isOfNotes { lfos[index].free[slot] = lfos[index].state[slot] }
        }
    }

    private func raiseLoudness(_ strip: Int, amp: Float = 0, mix: Float = 0) {
        loudness[strip].amp = max(loudness[strip].amp, amp)
        loudness[strip].mix = max(loudness[strip].mix, mix)
    }

    /// The note that has the ENVs of a track: the last one pressed, of those that play. nil without any.
    private func owner(_ track: Int) -> Int? {
        var owner: Int?
        for voice in places(track) where voices[voice].isActive && voices[voice].sampleID == tracks[track].sampleID {
            if owner.map({ voices[voice].order > voices[$0].order }) ?? true { owner = voice }
        }
        return owner
    }

    /// For the next block. From one note to another, they don't jump either.
    private func followENVs(_ count: Int) {
        let farthest = SIMD8<Double>(repeating: Double(count) * SamplerLFOState.fastest)
        for index in 0..<Self.trackCount where lfos[index].hasENVs && tracks[index].lfos.usesENVs {
            let last = lfos[index].envs.to
            var next = last
            if let owner = owner(index) { next += (tracks[index].lines.envs(at: voices[owner].position) - last).clamped(lowerBound: -farthest, upperBound: farthest) }
            lfos[index].envs = (last, next)
            lfos[index].state.follow(next)
            lfos[index].free.follow(next)
        }
    }

    private func advanceLFOs(_ count: Int) {
        var left = count
        while left > 0 {
            let step = min(left, SamplerLFOTrace.step - untracedFrames)
            for index in 0..<Self.trackCount where tracks[index].lfos.isUsed {
                let wiring = tracks[index].lfos, length = (tracks[index].portions.count > 0 ? lfos[index].length : nil) ?? tracks[index].region.length
                lfos[index].state.advance(step, wiring, wiring.used, sampleRate: sampleRate, speed: speed(index), length: length)
                lfos[index].free.advance(step, wiring, wiring.used, sampleRate: sampleRate, speed: tracks[index].sampleRate / sampleRate, length: length)
            }
            for index in 0..<Self.trackCount { feed(index, step) }
            left -= step
            untracedFrames += step
            if untracedFrames == SamplerLFOTrace.step { traceLFOs() }
        }
    }

    /// How fast the last note goes along the sound of a track. In grains, the key doesn't count. Frozen, the LFOs still go on.
    private func speed(_ index: Int) -> Double {
        let own = tracks[index].sampleRate / sampleRate, grain = tracks[index].grain
        if grain.isOn { return grain.speed > 0 ? own * grain.speed : own }
        return lfos[index].speed ?? own
    }

    /// The most that each note plays, on the tracks that are in grains.
    private var grainShare: Int {
        var notes = 0
        for index in 0..<Self.trackCount where tracks[index].grain.isOn || tracks[index].lfos.moves(SamplerParameter.grain.bit) {
            for voice in places(index) where voices[voice].isActive { notes += 1 }
        }
        return (Self.mostGrains / max(1, notes)).clamped(Self.fewestGrains, SamplerGrain.most)
    }

    /// What they move of the tracks and the master.
    private func moveStrips() {
        guard !wiring.strips.isEmpty else { return }
        movedTracks.update(from: tracks, count: Self.stripCount)
        var movesLevels = false
        for wire in wiring.strips {
            guard let value = value(wire) else { continue }
            let track = movedTracks + wire.strip
            switch wire.control {
            case .gain: track.pointee.gain = Float(pow(10, SamplerParameter.value(value, in: SamplerParameter.gains) / 20))
            case .pan:
                let position = 2 * value - 1, far = Float(max(0, cos(abs(position) * .pi / 2)))
                track.pointee.sides = position < 0 ? (1, far) : (far, 1)
                track.pointee.pan = position
            case .volume: (track.pointee.volume, movesLevels) = (value, true)
            case .mute: (track.pointee.isMuted, movesLevels) = (value >= 0.5, true)
            case .solo: (track.pointee.isSoloed, movesLevels) = (value >= 0.5, true)
            default: break
            }
        }
        guard movesLevels else { return }
        var hasSolo = false
        for index in 0..<Self.trackCount where movedTracks[index].isSoloed { hasSolo = true }
        for index in 0..<Self.stripCount {
            let track = movedTracks[index], isHeard = index == Self.master || track.isSoloed || !hasSolo
            movedTracks[index].level = isHeard && !track.isMuted ? Float(ListeningVolume.level(at: track.volume)) : 0
        }
    }

    private func traceLFOs() {
        untracedFrames = 0
        for track in 0..<Self.trackCount {
            let wiring = tracks[track].lfos, hasNote = lfos[track].state.hasNote && !lfos[track].areENVsOver, used = hasNote ? wiring.used : wiring.used & ~wiring.ofNotes
            for slot in 0..<SamplerSource.slotCount {
                let bit: UInt64 = 1 << UInt64(slot), isUsed = used & bit != 0
                trace.write(isUsed ? Float(lfos[track].state[slot]) : .nan, at: SamplerLFOTrace.place(slot, ofTrack: track, isFree: false))
                trace.write(isUsed ? Float(wiring.ofNotes & bit == 0 ? lfos[track].free[slot] : lfos[track].first[slot]) : .nan, at: SamplerLFOTrace.place(slot, ofTrack: track, isFree: true))
            }
        }
        trace.next()
    }

    /// Before its effects run.
    private func movePlugins(of strip: Int) {
        for wire in wiring.plugins where wire.strip == strip {
            if let value = value(wire) { effects[strip].setParameter(wire.control.parameter.id, to: wire.control.parameter.value(at: value), of: wire.control.id) }
        }
    }

    private func renderBlock(_ count: Int) {
        let size = vDSP_Length(count)
        followENVs(count)
        advanceLFOs(count)
        moveStrips()
        moveSources()
        advanceSources(Double(count) / sampleRate)
        let tracks = wiring.strips.isEmpty ? tracks : movedTracks, grainShare = grainShare
        // A tenth of a second to fall by 9 dB.
        let left = Float(exp(-Double(count) / (0.1 * sampleRate)))
        for strip in 0..<Self.stripCount { loudness[strip] = (loudness[strip].amp * left, loudness[strip].mix * left) }
        for channel in 0..<layout.count { vDSP_vclr(mix[channel], 1, size) }
        let sendsTracks = link?.sendsTracks ?? false
        for index in 0..<Self.trackCount {
            if sendsTracks {
                bed = stem
                for channel in 0..<layout.count { vDSP_vclr(stem[channel], 1, size) }
            }
            defer {
                if sendsTracks {
                    bed = mix
                    link?.write(stem, channels: layout.count, strip: index, count)
                    for channel in 0..<layout.count { vDSP_vadd(mix[channel], 1, stem[channel], 1, mix[channel], 1, size) }
                }
            }
            // The pan of a mono source is where it is in the room.
            let track = tracks[index], width = track.channels.count, isPoint = isPoint(index, track), levels = isPoint ? SIMD8(repeating: track.level) : track.levels
            let last = lastGains[index] ?? (track.gain, levels)
            // Those of a sound that was replaced by one with fewer channels, while it fades: they stay on their speakers, past the effects, which are for the new one.
            var isSilent = true, leaving = width..<width
            // All of them: the effects may be about to take more or fewer.
            for channel in 0..<SurroundLayout.mostChannels { vDSP_vclr(trackBuffers[channel], 1, size) }
            for voice in places(index) where voices[voice].isActive {
                isSilent = false
                let sounds = voices[voice].sampleID == track.sampleID
                if sounds { voices[voice].join(lfos[index].state, track, inputs) } else { leaving = width..<max(leaving.upperBound, voices[voice].channels.count) }
                // A loop that moves is looked at more often.
                let slice = sounds && track.lfos.moves(SamplerTrackWiring.loop) ? Self.movedLoopSize : count
                let (from, to) = lfos[index].envs, way = (to - from) / Double(count)
                for start in stride(from: 0, to: count, by: slice) where voices[voice].isActive {
                    let length = min(slice, count - start)
                    voices[voice].render(length, sampleRate: sampleRate, track: track, sounds: sounds, mostGrains: grainShare, envs: (from + way * Double(start), from + way * Double(start + length)), shared: lfos[index].state, inputs: inputs, into: trackBuffers, from: start)
                }
            }
            if !isSilent {
                // From what it was to what it is now along the block: a fader being moved doesn't crackle.
                for channel in 0..<leaving.upperBound { ramp(trackBuffers[channel], from: last.gain, to: track.gain, count) }
                let peaks = peaks(trackBuffers, width, size)
                outputs[index].raise(amp: peaks)
                raiseLoudness(index, amp: peaks.max())
            }
            // Without a note too: a reverb goes on.
            movePlugins(of: index)
            let isAffected = effects[index].process(trackBuffers, frames: count)
            if isAffected { hasEffects = true }
            guard !isSilent || isAffected else {
                lastGains[index] = nil
                forgetSpeakers(index, from: 0, count)
                continue
            }
            lastGains[index] = (track.gain, levels)
            for channel in 0..<leaving.upperBound { ramp(trackBuffers[channel], from: last.levels[channel], to: levels[channel], count) }
            let peaks = peaks(trackBuffers, width, size)
            outputs[index].raise(mix: peaks)
            raiseLoudness(index, mix: peaks.max())
            for channel in leaving {
                let place = SurroundLayout.mostChannels * index + channel
                if let speakers = lastSpeakers[place] { add(trackBuffers[channel], at: speakers, place: place, count) }
                send(trackBuffers[channel], level: sends[place].level ?? 0, place: place, count)
            }
            place(index, track, isPoint: isPoint, leaving: leaving, count)
        }
        raiseLoudness(Self.master, amp: peaks(mix, layout.count, size).max())
        movePlugins(of: Self.master)
        if effects[Self.master].process(mix, frames: count) { hasEffects = true }
        let levels = layout.balance(tracks[Self.master].level, tracks[Self.master].sides), last = lastMaster ?? levels
        lastMaster = levels
        for channel in 0..<layout.count { ramp(mix[channel], from: last[channel], to: levels[channel], count) }
        let peaks = peaks(mix, layout.count, size)
        outputs[Self.master].raise(mix: peaks)
        roomOutput.raise(mix: peaks)
        raiseLoudness(Self.master, mix: peaks.max())
        let sides = layout.count == 2 ? (peaks[0], peaks[1]) : foldedPeaks(size), isQuiet = peaks.max() < SamplerRecorder.silence
        mainWindowOutput.raise(mix: sides)
        if isQuiet { quietFrames += count } else { quietFrames = 0 }
        recorder?.write(mix, channels: layout.count, count, loudest: max(sides.0, sides.1), isQuiet: isQuiet)
        link?.write(mix, channels: layout.count, strip: Self.master, count)
        // Heard in the DAW: not twice.
        let volume = link?.isReceived == true ? 0 : Float(bitPattern: listening.load(ordering: .relaxed))
        for channel in 0..<layout.count { ramp(mix[channel], from: lastVolume, to: volume, count) }
        lastVolume = volume
    }

    // MARK: The room

    /// A mono track that is heard from one place. In stereo, one that was left where sounds are at first goes by as it is, with what its effects made of both sides.
    private func isPoint(_ index: Int, _ track: Track) -> Bool {
        guard track.channels.isMono else { return false }
        let mover = heardMovers[SurroundSourceID(track: index, side: .mono).index]
        guard layout.count == 2, mover.isAtHome else { return true }
        // Just put back there: once it has come.
        guard let last = lastSpeakers[SurroundLayout.mostChannels * index] else { return false }
        return last != layout.levels(ofMonoAt: SIMD2(track.pan, mover.place.y))
    }

    /// Adds a track to the speakers: each channel from its own place, or both sides together when it's one source.
    private func place(_ index: Int, _ track: Track, isPoint: Bool, leaving: Range<Int>, _ count: Int) {
        let size = vDSP_Length(count), movers = heardMovers, channels = track.channels, first = SurroundLayout.mostChannels * index
        let left = trackBuffers[0], right = trackBuffers[1]
        if isPoint {
            var half: Float = 0.5
            vDSP_vasm(left, 1, right, 1, &half, left, 1, size)
            let source = SurroundSourceID(track: index, side: .mono).index, place = movers[source].place(at: moverClocks[source])
            add(left, at: layout.levels(ofMonoAt: SIMD2((place.x + track.pan).clamped(-1, 1), place.y)), place: first, count)
            send(left, level: movers[source].lfe, cutoff: movers[source].lfeCutoff, place: first, count)
            forgetSpeakers(index, from: 1, but: leaving, count)
        } else if channels.isMono {
            vDSP_vadd(bed[0], 1, left, 1, bed[0], 1, size)
            vDSP_vadd(bed[1], 1, right, 1, bed[1], 1, size)
            forgetSpeakers(index, from: 0, but: leaving, count)
        } else {
            for channel in 0..<channels.count {
                let side = Int(channels.sides[channel])
                var levels = SIMD8<Float>.zero
                if side >= 0 {
                    let source = index * SurroundSourceID.Side.count + side
                    levels = layout.levels(at: movers[source].place(at: moverClocks[source]))
                    send(trackBuffers[channel], level: movers[source].lfe, cutoff: movers[source].lfeCutoff, place: first + channel, count)
                } else if layout.lfe >= 0 {
                    // The LFE of the sound isn't in the room. Without that speaker, it's left out, as anywhere.
                    levels[layout.lfe] = 1
                    send(nil, place: first + channel, count)
                }
                add(trackBuffers[channel], at: levels, place: first + channel, count)
            }
            forgetSpeakers(index, from: channels.count, but: leaving, count)
        }
    }

    /// From where it was: 5 ms at least from a speaker to another, or a source that jumps would click.
    private func add(_ samples: UnsafeMutablePointer<Float>, at aim: SIMD8<Float>, place: Int, _ count: Int) {
        let last = lastSpeakers[place] ?? aim, farthest = SIMD8(repeating: Float(count) / Float(0.005 * sampleRate))
        let levels = last + (aim - last).clamped(lowerBound: -farthest, upperBound: farthest), size = vDSP_Length(count)
        for channel in 0..<layout.count {
            if last[channel] == levels[channel] {
                if levels[channel] == 1 {
                    vDSP_vadd(bed[channel], 1, samples, 1, bed[channel], 1, size)
                } else if levels[channel] != 0 {
                    var level = levels[channel]
                    vDSP_vsma(samples, 1, &level, bed[channel], 1, bed[channel], 1, size)
                }
            } else {
                var level = last[channel], step = (levels[channel] - last[channel]) / Float(count)
                vDSP_vrampmuladd(samples, 1, &level, &step, bed[channel], 1, size)
            }
        }
        lastSpeakers[place] = levels
    }

    /// Adds a channel of a track to the LFE, through its own filter. nil: what is left in the filter.
    private func send(_ samples: UnsafeMutablePointer<Float>?, level: Float = 0, cutoff: Double? = nil, place: Int, _ count: Int) {
        guard layout.lfe >= 0 else { return }
        sends[place].process(samples.map { UnsafePointer($0) }, level: level, cutoff: cutoff, sampleRate: sampleRate, into: bed[layout.lfe], count)
    }

    /// The next time, these channels of a track start right where they are.
    private func forgetSpeakers(_ index: Int, from channel: Int, but kept: Range<Int> = 0..<0, _ count: Int) {
        for channel in channel..<SurroundLayout.mostChannels where !kept.contains(channel) {
            let place = SurroundLayout.mostChannels * index + channel
            lastSpeakers[place] = nil
            send(nil, place: place, count)
        }
    }

    private func peaks(_ buffers: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, _ channels: Int, _ size: vDSP_Length) -> SIMD8<Float> {
        var peaks = SIMD8<Float>.zero
        for channel in 0..<channels { peaks[channel] = peak(buffers[channel], size) }
        return peaks
    }

    /// Those of the master once in stereo. The tracks are done with their buffers.
    private func foldedPeaks(_ size: vDSP_Length) -> (Float, Float) {
        let left = trackBuffers[0], right = trackBuffers[1]
        vDSP_vclr(left, 1, size)
        vDSP_vclr(right, 1, size)
        for channel in 0..<layout.count {
            var toLeft = layout.foldLeft[channel], toRight = layout.foldRight[channel]
            if toLeft != 0 { vDSP_vsma(mix[channel], 1, &toLeft, left, 1, left, 1, size) }
            if toRight != 0 { vDSP_vsma(mix[channel], 1, &toRight, right, 1, right, 1, size) }
        }
        return (peak(left, size), peak(right, size))
    }

    private func ramp(_ samples: UnsafeMutablePointer<Float>, from: Float, to: Float, _ count: Int) {
        if from == to {
            guard to != 1 else { return }
            var level = to
            vDSP_vsmul(samples, 1, &level, samples, 1, vDSP_Length(count))
        } else {
            var level = from, step = (to - from) / Float(count)
            vDSP_vrampmul(samples, 1, &level, &step, samples, 1, vDSP_Length(count))
        }
    }

    private func peak(_ samples: UnsafeMutablePointer<Float>, _ count: vDSP_Length) -> Float {
        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, count)
        return peak
    }

    /// Each buffer is an output.
    private func route(_ count: Int, to output: UnsafeMutableAudioBufferListPointer, from start: Int) {
        for index in 0..<output.count {
            guard let data = output[index].mData?.assumingMemoryBound(to: Float.self) else { continue }
            let destination = data + start
            vDSP_vclr(destination, 1, vDSP_Length(count))
            guard index < routedOutputs else { continue }
            for channel in 0..<layout.count {
                var level = routing[index * SurroundLayout.mostChannels + channel]
                if level != 0 { vDSP_vsma(mix[channel], 1, &level, destination, 1, destination, 1, vDSP_Length(count)) }
            }
        }
    }

    /// Where the LFOs of a track are along its sound. `voice`: the last note.
    private func showLFOs(_ index: Int, at voice: Int?) {
        let track = tracks[index], wiring = track.lfos
        for lfo in 0..<SamplerLFO.count {
            guard track.sampleID != 0, wiring.used & 1 << UInt64(lfo) != 0 else {
                outputs[index].setLFO(lfo, nil)
                continue
            }
            // Its own in the note, when it moves something there.
            let voice = voice.flatMap { voices[$0].sampleID == track.sampleID ? $0 : nil }
            let state = voice.flatMap { voices[$0].lfoState(lfo) } ?? lfos[index].state
            let wave = state.wave(lfo, wiring), own = track.sampleRate / sampleRate
            let speed = voice.map { voices[$0].pace } ?? (track.grain.isOn ? (track.grain.speed > 0 ? own * track.grain.speed : own) : own * exp2(track.tuning / 12))
            let pace = wave.rate > 0 ? wave.rate / sampleRate / speed : 1 / Double(max(1, voice.map { voices[$0].length } ?? track.region.length))
            outputs[index].setLFO(lfo, voice.map { SamplerLFOPicture(phase: state.phase(lfo), pace: pace, position: voices[$0].position, value: state[lfo], wave: wave) }
                ?? SamplerLFOPicture(phase: state.phase(lfo), pace: pace, region: track.region, value: state[lfo], wave: wave))
        }
    }

    private func publish() {
        showSources()
        var active = 0
        for track in 0..<Self.trackCount {
            var latest = 0, position: Int?, shown: Int?, playheads = 0, grains = 0
            for voice in places(track) where voices[voice].isActive {
                active += 1
                if voices[voice].order > latest {
                    latest = voices[voice].order
                    position = Int(voices[voice].position)
                    shown = voice
                }
                if voices[voice].showsPlayhead, playheads < SamplerTrackOutput.mostPlayheads {
                    outputs[track].setPlayhead(playheads, Int(voices[voice].position))
                    playheads += 1
                }
            }
            outputs[track].setPlayhead(position)
            outputs[track].setPlayheadCount(playheads)
            // The last note's first: there may be too many.
            if let shown {
                grains = voices[shown].grains.show(in: outputs[track], after: 0, level: voices[shown].gain)
                for voice in places(track) where voice != shown && voices[voice].isActive { grains = voices[voice].grains.show(in: outputs[track], after: grains, level: voices[voice].gain) }
            }
            outputs[track].setGrainCount(grains)
            showLFOs(track, at: shown)
        }
        // Before the notes, so that nothing is seen between the last one and its reverb.
        let isRinging = hasEffects && Double(quietFrames) < 0.3 * sampleRate
        if active == 0, !isRinging { for track in 0..<Self.trackCount where lfos[track].hasENVs { lfos[track].areENVsOver = true } }
        ringing.store(isRinging, ordering: .releasing)
        // A key that is down counts as a note: the engine goes on until it's up.
        sounding.store(active + armedCount, ordering: .releasing)
    }
}
