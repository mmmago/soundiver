import AVFoundation
import Observation

/// Plays a portion of a file. Pitch, gain and volume can change while it plays.
/// With a pitch program, what is to be heard is rendered first, then played instead of the file.
/// With effects, the chain comes after the gain, and the routing to the interface after the chain.
@MainActor @Observable
final class PreviewPlayer {
    /// Also while the program renders.
    private(set) var isPlaying = false
    /// The program is rendering what is to be heard.
    private(set) var isPitching = false
    /// Wound like a tape with ← or →. It's also playing.
    private(set) var isShuttling = false
    private(set) var error: String?

    var settings = AudioSettings() {
        didSet {
            if settings != oldValue { applySettings() }
            // Also in what was read ahead, and even in the block being heard: no need to start again.
            if settings.clipGain != oldValue.clipGain {
                feeder?.clipGain = fed(settings.clipGain)
                tape?.setClipGain(settings.clipGain)
            }
            if settings.image != oldValue.image {
                feeder?.image = settings.image
                tape?.setImage(settings.image)
            }
            if settings.pitchLine != oldValue.pitchLine { followPitchLine() }
            if settings.conversion != oldValue.conversion {
                restart()
            } else if Self.rendersDifferently(settings, oldValue) {
                // The slider changes the speed or the fine pitch at each step of the mouse.
                if Self.changesGradually(settings, oldValue) { restartOnceSettled() } else { restart() }
            }
        }
    }
    /// The longest a program renders to be heard: playback stops there.
    static let longestPitched = 600.0
    /// How long the speed change or the fine pitch stay as they are before the program renders them, while the last render
    /// goes on playing.
    static let settlingTime = Duration.milliseconds(200)
    /// The channels heard alone, among those shown. Playback goes on from the same place.
    var solo: Set<Int> = [] { didSet { if solo != oldValue { restart() } } }
    /// Where the soloed channels are heard. nil: where they're heard anyway.
    var soloOutput: SoloOutput? { didSet { if soloOutput != oldValue, !solo.isEmpty { restart() } } }
    /// Listening level only: the position of the fader, from 0 to 1 (see `ListeningVolume`). It's never part of what is sent to Pro Tools.
    var volume: Double = ListeningVolume.unity { didSet { applyVolume() } }

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let node = AVAudioPlayerNode()
    @ObservationIgnored private let varispeed = AVAudioUnitVarispeed()
    @ObservationIgnored private let timePitch = AVAudioUnitTimePitch()
    @ObservationIgnored private let gain = AVAudioUnitEQ(numberOfBands: 1)
    /// After the main mixer, for the volume over 0 dB: the mixer's own volume stops there.
    @ObservationIgnored private let boost = AVAudioUnitEQ(numberOfBands: 1)
    /// Last, so that stopping fades everything out, the effects' tail included.
    @ObservationIgnored private let fade: AVAudioUnitEffect
    @ObservationIgnored private let fader: FadeRenderer
    @ObservationIgnored private var feeder: Feeder?
    /// In place of `feeder` while it's wound like a tape.
    @ObservationIgnored private var tape: TapeFeeder?
    /// How the tape was when it started to be wound, in frames of the portions.
    @ObservationIgnored private var tapeStart = (position: 0, speed: 0.0, forward: true)
    @ObservationIgnored private var portions = Portions()
    @ObservationIgnored private var url: URL?
    /// What is played, when it's what the program wrote with the speed changed: where it starts in the file, and how many frames of the
    /// file each of its frames is. The playhead is always counted in frames of the file.
    @ObservationIgnored private var playedFile = (offset: 0, stretch: 1.0)
    /// The formats the engine is connected with. nil when it has to be connected again.
    @ObservationIgnored private var connection: Connection?
    @ObservationIgnored private let routing: OutputRouting
    @ObservationIgnored private let effects: EffectChain
    @ObservationIgnored private var generation = 0
    /// Waits for the last sound to fade out, then for the program to render.
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Waits for the pitch line to settle, then starts again with it.
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// The last sound fades out, then the player stops.
    @ObservationIgnored private var releasing: Task<Void, Never>?
    /// Sets the pitch from the pitch line where the sound is, as it plays.
    @ObservationIgnored private var pitchFollower: Task<Void, Never>?

    /// The device the engine was last set to. nil when it was refused.
    @ObservationIgnored private var boundOutput: AudioDeviceID?
    /// Keeps the engine on the output chosen in the settings, see `keepOutput`.
    @ObservationIgnored private var outputKeeper: Task<Void, Never>?
    /// The last `played` seen by `outputKeeper`: the engine doesn't tell any more once it has stopped.
    @ObservationIgnored private var lastPlayed: Int?

    private struct Connection: Equatable {
        let rate: Double, channels: Int, deviceRate: Double, deviceChannels: Int
        /// The outputs of the effects, which do the routing. nil without effects.
        let effectOutputs: Int?
    }

    /// The longest the effects' tail is heard once the sound has ended.
    static let longestTail = 8.0

    init(routing: OutputRouting, effects: EffectChain) {
        self.routing = routing
        self.effects = effects
        FadeUnit.registration
        fade = AVAudioUnitEffect(audioComponentDescription: FadeUnit.componentDescription)
        fader = (fade.auAudioUnit as! FadeUnit).renderer
        for unit in [node, varispeed, timePitch, gain, boost, fade, effects.node] { engine.attach(unit) }
        timePitch.overlap = 32
        gain.bands[0].bypass = true
        boost.bands[0].bypass = true
        applyVolume()
        applySettings()
        // Headphones plugged in, another output chosen: the engine stops and has to be started again.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                routing.refresh()
                // It went to macOS's new output, at another rate, instead of the chosen one: playback goes on there.
                if self.isPlaying, self.hasLeftOutput {
                    self.connection = nil
                    self.restart()
                    return
                }
                // It can come late, once playback has started again on the new output.
                let output = self.engine.outputNode.outputFormat(forBus: 0)
                if self.engine.isRunning, let connection = self.connection, connection.deviceRate == output.sampleRate,
                   connection.deviceChannels == Int(output.channelCount) { return }
                self.connection = nil
                self.stop()
            }
        }
        routing.changed = { [weak self] in self?.restart() }
        // Another output chosen in macOS or in the settings, or the chosen one plugged in or unplugged: playback goes on there.
        routing.deviceChanged = { [weak self] in self?.restart() }
        // The first effect is added, or the last one removed: it's connected again.
        effects.usageChanged = { [weak self] in self?.restart() }
    }

    /// Plays the portions of the file one after the other, then stops.
    func play(_ url: URL, _ portions: Portions) {
        stop()
        error = nil
        guard !portions.isEmpty, let first = portions.start, let end = portions.end else { return }
        self.url = url
        self.portions = portions
        let program = settings.usesProgram ? settings.program : nil
        playedFile = (0, 1)
        guard program != nil || releasing != nil else {
            start(url, portions)
            return
        }
        isPlaying = true
        let (generation, settings, release) = (generation, settings, releasing)
        pending = Task {
            await release?.value
            guard generation == self.generation else { return }
            guard let program else {
                start(url, portions)
                return
            }
            isPitching = true
            do {
                let rate = try AVAudioFile(forReading: url).processingFormat.sampleRate
                let span = first..<min(end, first + Int(rate * Self.longestPitched))
                let pitched = try await PitchedFiles.shared.file(for: url, frames: span, change: settings.programChange, program: program)
                guard generation == self.generation else { return }
                isPitching = false
                // As long as the source, but for the speed change: what is heard is still counted in frames of the file.
                let stretch = settings.programStretch
                self.start(pitched, portions.relative(to: span).scaled(by: stretch), offset: span.lowerBound, stretch: 1 / stretch)
            } catch {
                guard generation == self.generation, !(error is CancellationError) else { return }
                stop()
                self.error = "Can't change the pitch: \(error.localizedDescription)"
            }
        }
    }

    /// Plays `portions` of `url`, which is the file or what the program made of it, from `offset` in the file, each of its frames being
    /// `stretch` frames of the file.
    private func start(_ url: URL, _ portions: Portions, offset: Int = 0, stretch: Double = 1) {
        do {
            let file = try AVAudioFile(forReading: url)
            let (format, channels) = try prepare(file)
            generation += 1
            // Its clip gain is on its own frames.
            playedFile = stretch == 1 ? (0, 1) : (offset, stretch)
            // A reverb or a delay is heard to its end: until it's silent, or for as long as the plugins say.
            let tail = effects.isUsed ? min(effects.tail, Self.longestTail) : 0
            let feeder = Feeder(file: file, portions: portions, node: node, format: format, channels: channels, image: settings.image,
                                clipGain: fed(settings.clipGain), offset: stretch == 1 ? offset : 0) { [weak self, generation] in
                Task { @MainActor in
                    let end = ContinuousClock.now + .seconds(tail)
                    while tail > 0, ContinuousClock.now < end, let self, self.generation == generation, self.effects.quietTime < 0.3 {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    guard let self, self.generation == generation else { return }
                    self.stop()
                }
            }
            self.feeder = feeder
            feeder.start()
            applySettings()
            applyPitch(at: self.portions.start)
            fader.open()
            node.play()
            isPlaying = true
            followPitchLine()
            keepOutput()
        } catch {
            stop()
            connection = nil
            self.error = "Can't play this file: \(error.localizedDescription)"
        }
    }

    /// Connects the engine for the channels of the file, and starts it. Returns what the player node is to be given: the width and
    /// the pan are applied by what feeds it, so that they can change while the sound plays.
    private func prepare(_ file: AVAudioFile) throws -> (format: AVAudioFormat, channels: HeardChannels) {
        let rate = file.processingFormat.sampleRate
        bindOutput()
        let output = engine.outputNode.outputFormat(forBus: 0)
        let channels = Int(file.processingFormat.channelCount)
        let conversion = settings.conversion.map(from: channels)
        let outputs = max(1, Int(output.channelCount))
        var routed = routing.channelMap(format: settings.conversion.likelyLayout(from: channels), channels: conversion.gains.count, outputs: outputs)
        let soloed = solo.filter { $0 < conversion.gains.count }
        let solo = soloed.isEmpty ? nil : ChannelSolo(channels: soloed, outputs: soloOutput?.outputs(on: routing.device))
        if let solo {
            routed = solo.routing(routed, channels: conversion.gains.count, outputs: outputs)
        }
        let usesEffects = effects.isUsed
        // The effects get the channels of the sound, and route them themselves.
        let heard = HeardChannels(conversion: conversion, routing: usesEffects ? nil : routed, solo: solo)
        let format = AVAudioFormat.float(sampleRate: rate, channels: heard.count)
        let connection = Connection(rate: rate, channels: heard.count, deviceRate: output.sampleRate, deviceChannels: Int(output.channelCount),
                                    effectOutputs: usesEffects ? routed.gains.count : nil)
        if connection != self.connection {
            engine.stop()
            engine.connect(node, to: varispeed, format: format)
            engine.connect(varispeed, to: timePitch, format: format)
            engine.connect(timePitch, to: gain, format: format)
            engine.disconnectNodeOutput(effects.node)
            if usesEffects {
                effects.prepare(sampleRate: rate, channels: heard.count)
                engine.connect(gain, to: effects.node, format: format)
                engine.connect(effects.node, to: engine.mainMixerNode, format: .float(sampleRate: rate, channels: routed.gains.count))
            } else {
                engine.connect(gain, to: engine.mainMixerNode, format: format)
            }
            // With every output of the interface, in order: the engine would choose by itself where to send the sound otherwise.
            if output.channelCount > 0 {
                let device = AVAudioFormat.float(sampleRate: output.sampleRate, channels: Int(output.channelCount))
                engine.connect(engine.mainMixerNode, to: boost, format: device)
                engine.connect(boost, to: fade, format: device)
                engine.connect(fade, to: engine.outputNode, format: device)
            }
            self.connection = connection
        }
        applyVolume()
        if usesEffects {
            effects.route(routed)
            effects.reset()
        }
        if !engine.isRunning { try engine.start() }
        return (format, heard)
    }

    // MARK: Tape

    /// Winds the sound like a tape, from `frame`, for as long as the key is held: until `stop`, or something else is played. While it's
    /// already being wound, it turns back instead. Its pitch is only that of the tape's speed: the pitch slider and line are for playback.
    func shuttle(_ url: URL, _ portions: Portions, from frame: Int, forward: Bool) {
        if isShuttling, url == self.url, portions == self.portions {
            tapeStart.forward = forward
            tape?.turn(forward: forward)
        } else {
            // From playback, the tape is already at its speed.
            wind(url, portions, from: portions.offset(of: frame), speed: isPlaying && !isShuttling && !isPitching ? 1 : 0, forward: forward)
        }
    }

    private func wind(_ url: URL, _ portions: Portions, from position: Int, speed: Double, forward: Bool) {
        stop()
        error = nil
        guard !portions.isEmpty else { return }
        self.url = url
        self.portions = portions
        tapeStart = (position, speed, forward)
        isPlaying = true
        isShuttling = true
        guard let release = releasing else {
            startTape()
            return
        }
        pending = Task { [generation] in
            await release.value
            if generation == self.generation { startTape() }
        }
    }

    private func startTape() {
        guard let url else { return }
        do {
            let file = try AVAudioFile(forReading: url)
            let (format, channels) = try prepare(file)
            playedFile = (0, 1)
            let reader = TapeReader(file: file, portions: portions, channels: channels, image: settings.image, format: format, clipGain: settings.clipGain,
                                    position: tapeStart.position, speed: tapeStart.speed, forward: tapeStart.forward)
            let tape = TapeFeeder(reader: reader, node: node, sampleRate: format.sampleRate)
            self.tape = tape
            tape.start()
            applySettings()
            fader.open()
            node.play()
            keepOutput()
        } catch {
            stop()
            connection = nil
            self.error = "Can't play this file: \(error.localizedDescription)"
        }
    }

    /// Where the tape is, in frames of the portions, and its speed.
    private var tapeState: (position: Int, speed: Double) {
        guard let tape else { return (tapeStart.position, tapeStart.speed) }
        let time = node.lastRenderTime.flatMap(node.playerTime)
        let state = tape.state(at: max(0, Int(time?.sampleTime ?? 0)))
        return (Int(state.position.rounded()), state.speed)
    }

    /// The device the engine plays on.
    var outputID: AudioDeviceID? { engine.outputDeviceID }

    func setOutputID(_ id: AudioDeviceID) -> Bool { engine.setOutputDeviceID(id) }

    /// The engine doesn't always follow the output chosen in macOS (it can stay on the one it started with, while the routing
    /// shows the new one), and knows nothing of the one chosen in the settings: its output is set before each sound.
    private func bindOutput() {
        guard let device = routing.deviceID else { return }
        guard outputID != device else {
            boundOutput = device
            return
        }
        engine.stop()
        node.stop()
        boundOutput = nil
        if setOutputID(device) {
            boundOutput = device
            // Its outputs and rate may be others: connected again.
            connection = nil
        }
    }

    /// The engine isn't on the output chosen in the settings any more.
    private var hasLeftOutput: Bool {
        routing.usesChosenDevice && hasMoved
    }

    /// The engine has gone to another device by itself.
    private var hasMoved: Bool { boundOutput != nil && outputID != boundOutput }

    /// When another output is chosen in macOS, the engine goes there by itself, almost a second later and without telling, even
    /// from a device it was set to. While it plays on the one chosen in the settings, it's brought back, from the same place.
    private func keepOutput() {
        outputKeeper?.cancel()
        outputKeeper = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying else { return }
                let played = self.played
                if self.hasLeftOutput { return self.restart() }
                if let played { self.lastPlayed = played }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    /// The selection changed while it plays. What is still to be heard follows it, without starting again when what was
    /// read ahead is still the same. Another selection, which doesn't go on from what was heard, waits to be played.
    func follow(_ url: URL, _ portions: Portions) {
        guard isPlaying, !isShuttling, url == self.url, let base = self.portions.start else { return }
        // What playback had already passed when it started stays behind.
        let new = portions.from(base)
        guard new != self.portions else { return }
        if !settings.usesProgram, let feeder, feeder.follow(new) {
            self.portions = new
            return
        }
        let heard = played ?? 0
        let common = min(heard, new.length)
        guard new.prefix(common) == self.portions.prefix(common) else { return }
        // Nothing left after the playhead: it stops.
        play(url, new.dropping(heard))
    }

    func stop() {
        generation += 1
        pitchFollower?.cancel()
        pitchFollower = nil
        outputKeeper?.cancel()
        outputKeeper = nil
        lastPlayed = nil
        pending?.cancel()
        pending = nil
        settling?.cancel()
        settling = nil
        isPitching = false
        feeder?.cancel()
        feeder = nil
        tape?.cancel()
        tape = nil
        isPlaying = false
        isShuttling = false
        release()
    }

    /// Cut, the sound would click: it fades out, then the player stops. The next sound waits for it.
    private func release() {
        guard releasing == nil, node.isPlaying else { return }
        guard engine.isRunning else {
            node.stop()
            return
        }
        fader.close()
        let end = ContinuousClock.now + .milliseconds(150)
        releasing = Task { [node, fader] in
            while !fader.isSilent, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(3)) }
            node.stop()
            releasing = nil
        }
    }

    /// The frame of the file being heard.
    var position: Int? { isShuttling ? portions.frame(after: tapeState.position) : played.map(portions.frame) }

    /// How many frames of the file were heard.
    private var played: Int? {
        guard isPlaying, feeder != nil, let time = node.lastRenderTime, let played = node.playerTime(forNodeTime: time) else { return nil }
        return Int((Double(played.sampleTime) * playedFile.stretch).rounded())
    }

    /// The clip gain on the frames of what is played.
    private func fed(_ clipGain: ClipGain) -> ClipGain {
        playedFile.stretch == 1 ? clipGain : clipGain.shifted(by: -playedFile.offset).scaled(by: 1 / playedFile.stretch)
    }

    /// What is ready to be played already has its format, routing and program pitch: it goes on from the same place with the new ones.
    private func restart() {
        guard let url, isPlaying else { return }
        if isShuttling {
            let state = tapeState
            return wind(url, portions, from: state.position, speed: state.speed, forward: tapeStart.forward)
        }
        // The player's clock is that of the device: it means nothing on another one.
        play(url, (hasMoved ? lastPlayed : played ?? lastPlayed).map(portions.dropping) ?? portions)
    }

    /// `restart`, once the slider hasn't moved for a while.
    private func restartOnceSettled() {
        settling?.cancel()
        guard isPlaying else { return }
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settlingTime)
            guard !Task.isCancelled else { return }
            self?.restart()
        }
    }

    /// The program renders both the same but for the pitch line, the speed change, or less than a semitone of the slider's pitch (⌃-drag).
    /// Without anything left to render, there's nothing to wait for.
    private static func changesGradually(_ new: AudioSettings, _ old: AudioSettings) -> Bool {
        var old = old
        old.pitchLine = new.pitchLine
        old.speedChange = new.speedChange
        if abs(new.semitones - old.semitones) < 1 { old.semitones = new.semitones }
        return new.usesProgram && !rendersDifferently(new, old)
    }

    private static func rendersDifferently(_ new: AudioSettings, _ old: AudioSettings) -> Bool {
        guard new.usesProgram else { return old.usesProgram }
        guard old.usesProgram, new.program == old.program, new.programPitches == old.programPitches, new.programSpeeds == old.programSpeeds else { return true }
        return new.programPitches && new.semitones != old.semitones
            || new.programSpeeds && new.speedChange != old.speedChange
    }

    private func applyVolume() {
        let level = ListeningVolume.level(at: volume)
        engine.mainMixerNode.outputVolume = Float(min(1, level))
        boost.globalGain = level > 1 ? Float(20 * log10(level)) : 0
        boost.bypass = level <= 1
    }

    private func applySettings() {
        // The program has already done it, and a tape being wound has its own pitch and speed.
        let shifts = settings.shiftsPitch && !settings.programPitches && !isShuttling
        let stretch = isShuttling || settings.programSpeeds ? 1 : settings.speedChange.ratio
        varispeed.bypass = !shifts || settings.keepsLength
        timePitch.bypass = !(shifts && settings.keepsLength) && stretch == 1
        timePitch.rate = Float(stretch)
        applyPitch(at: position ?? portions.start)
        gain.globalGain = Float(settings.gain)
    }

    /// The pitch at `frame` of the file: the slider's, and the pitch line's there.
    private func applyPitch(at frame: Int?) {
        let semitones = settings.programPitches ? 0 : settings.semitones(at: Double(frame ?? 0))
        varispeed.rate = settings.keepsLength ? 1 : Float(pow(2, semitones / 12))
        timePitch.pitch = settings.keepsLength ? Float(semitones * 100) : 0
    }

    /// While it plays, the pitch follows the line, a hundred times a second.
    private func followPitchLine() {
        pitchFollower?.cancel()
        pitchFollower = nil
        guard isPlaying, !isShuttling, !settings.pitchLine.isEmpty, !settings.programPitches else {
            applyPitch(at: position ?? portions.start)
            return
        }
        pitchFollower = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying else { return }
                if let position = self.position { self.applyPitch(at: position) }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    /// Reads the file a little ahead of what is played, on its own queue.
    private final class Feeder: @unchecked Sendable {
        private let queue = DispatchQueue(label: "Soundiver.preview", qos: .userInteractive)
        private let file: AVAudioFile
        private let node: AVAudioPlayerNode
        private let format: AVAudioFormat
        private let channels: HeardChannels
        /// On the queue: the channels with the pan.
        private var map: ChannelMap
        /// Where the file played starts in the one the line was drawn on.
        private let offset: Int
        private let finished: @Sendable () -> Void
        /// What it plays, and what of it is still to be read.
        private var portions: Portions
        private var remaining: [Range<Int>]
        /// Frames given to the player, and those it hasn't used yet.
        private var scheduled = 0
        private var ahead = 0
        /// Blocks given to the player: the end is when the last one has been heard.
        private var blocks = 0
        private var isDone = false
        private static let wantedAhead = 65536
        private let lock = NSLock()
        private var cancelled = false
        private var lockedClipGain: ClipGain
        /// Changed on the main thread, read on the queue. The blocks the player hasn't used up yet are rewritten with it.
        var clipGain: ClipGain {
            get { lock.withLock { lockedClipGain } }
            set {
                lock.withLock { lockedClipGain = newValue }
                queue.async { self.rescale() }
            }
        }
        /// The same, but the blocks are also mapped again from what was read: the width and the pan come before the routing.
        var image: StereoImage {
            didSet {
                let image = image
                queue.async { self.remap(image) }
            }
        }
        /// A block given to the player: what was read from the file, the same mapped and faded but before the clip gain, and where it
        /// starts in the file the line was drawn on.
        private struct Queued {
            let id: Int
            let block: AVAudioPCMBuffer
            let input: AVAudioPCMBuffer
            let unscaled: AVAudioPCMBuffer
            let portion: Range<Int>
            let frames: Range<Int>
            let start: Int
        }
        /// On the queue. The player reads its blocks where they are, without copying them: changed, they are heard changed.
        private var queued: [Queued] = []
        /// Each portion fades in and out over so many frames, so that it doesn't click where it starts and ends.
        private let fadeFrames: Int
        /// The last block given to the player fades out: what follows it has to fade in.
        private var endsFaded = false

        init(file: AVAudioFile, portions: Portions, node: AVAudioPlayerNode, format: AVAudioFormat, channels: HeardChannels, image: StereoImage,
             clipGain: ClipGain, offset: Int, finished: @escaping @Sendable () -> Void) {
            self.file = file
            self.channels = channels
            self.image = image
            map = channels.map(image)
            lockedClipGain = clipGain
            self.offset = offset
            self.node = node
            self.format = format
            self.finished = finished
            self.portions = portions
            remaining = portions.ranges
            fadeFrames = max(1, Int(format.sampleRate * 0.005))
        }

        /// The first blocks are ready before playback starts, so that it starts cleanly.
        func start() {
            queue.sync { feed() }
        }

        /// Goes on with `portions` instead, if what the player was given so far is also their start, and there is more to read.
        func follow(_ portions: Portions) -> Bool {
            queue.sync {
                // After a fade-out, the sound starts again with a fade-in, see `PreviewPlayer.play`.
                guard !isDone, !endsFaded, !lock.withLock({ cancelled }), portions.length > scheduled,
                      portions.prefix(scheduled) == self.portions.prefix(scheduled) else { return false }
                self.portions = portions
                remaining = portions.dropping(scheduled).ranges
                feed()
                return true
            }
        }

        func cancel() {
            lock.withLock { cancelled = true }
        }

        private func rescale() {
            let line = clipGain
            for item in queued { line.apply(item.unscaled, into: item.block, from: item.start) }
        }

        private func remap(_ image: StereoImage) {
            let map = channels.map(image)
            guard map != self.map else { return }
            self.map = map
            for item in queued {
                map.apply(item.input, into: item.unscaled)
                item.unscaled.fadeEdges(of: item.portion, over: fadeFrames, frames: item.frames)
            }
            rescale()
        }

        private func feed() {
            while ahead < Self.wantedAhead, !remaining.isEmpty, !lock.withLock({ cancelled }) { feedBlock() }
        }

        private func feedBlock() {
            let range = remaining[0]
            let size = AVAudioFrameCount(min(range.count, 16384))
            if file.framePosition != range.lowerBound { file.framePosition = AVAudioFramePosition(range.lowerBound) }
            guard let input = try? file.makeBuffer(size), (try? input.fill(from: file)) != nil, input.frameLength > 0,
                  let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size) else {
                remaining = []
                isDone = true
                finished()
                return
            }
            let count = Int(input.frameLength)
            let portion = portions.portion(at: range.lowerBound) ?? range
            let unscaled = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size)!
            map.apply(input, into: unscaled)
            unscaled.fadeEdges(of: portion, over: fadeFrames, frames: range.lowerBound..<range.lowerBound + count)
            clipGain.apply(unscaled, into: block, from: offset + range.lowerBound)
            endsFaded = range.lowerBound + count >= portion.upperBound - fadeFrames
            ahead += count
            scheduled += count
            blocks += 1
            let id = blocks
            queued.append(Queued(id: id, block: block, input: input, unscaled: unscaled, portion: portion,
                                 frames: range.lowerBound..<range.lowerBound + count, start: offset + range.lowerBound))
            remaining[0] = range.lowerBound + count..<range.upperBound
            if remaining[0].isEmpty { remaining.removeFirst() }
            // The last for now: it ends playback once heard, unless the portions were extended in the meantime.
            let isLast = remaining.isEmpty
            lock.withLock {
                guard !cancelled else { return }
                node.scheduleBuffer(block, completionCallbackType: isLast ? .dataPlayedBack : .dataConsumed) { [weak self] _ in
                    guard let self else { return }
                    self.queue.async {
                        self.ahead -= count
                        self.queued.removeAll { $0.id == id }
                        if self.remaining.isEmpty, id == self.blocks {
                            self.isDone = true
                            self.finished()
                        } else {
                            self.feed()
                        }
                    }
                }
            }
        }
    }
}
