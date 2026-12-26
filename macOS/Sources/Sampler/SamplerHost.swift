import AVFoundation
import Synchronization
import os

/// The DAW in place of the sampler's own engine, in its plug-in: it says when to render, for which speakers, and gives the notes with the frame where each starts. They're played on the audio
/// thread, as the model would (`SamplerModel.receive`): the main thread may be late, and a bounce doesn't wait for it.
final class SamplerHost: @unchecked Sendable {
    /// A message of a channel of MIDI 1.0, whatever the channel.
    struct Message {
        var frame = 0
        var status: UInt8 = 0, first: UInt8 = 0, second: UInt8 = 0
    }

    /// How the keyboard is set.
    struct Keyboard: Equatable {
        /// The level of a note for each velocity.
        var levels = (0...127).map { MIDIMessage.level(ofVelocity: $0) }
        var transposition = 0
        var holdsNotes = false
        var usesPedal = true
        /// A bit for each.
        var tracks: UInt8 = 0
    }

    let renderer: SamplerRenderer
    /// Rendering, or what the main thread does in its place: never both.
    private let gate = OSAllocatedUnfairLock()
    private let lastRender = Atomic<UInt64>(0)
    /// A bounce, faster or slower than it's heard: nothing may be left out.
    private let offline = Atomic<Bool>(false)

    /// Under the gate.
    private var sampleRate = 48000.0
    private(set) var speakers: [Speaker] = [.left, .right]
    private var room = ChannelFormat.stereo
    private var isPrepared = false
    private let list: UnsafeMutableAudioBufferListPointer
    private static let mostChannels = 64

    /// The audio thread's own.
    private let levels: UnsafeMutablePointer<Float>
    private var transposition = 0, holdsNotes = false, usesPedal = true, tracks: UInt8 = 0
    /// What each key that is down plays. -1: it isn't down.
    private let sounding: UnsafeMutablePointer<Int>
    private let pedalled: UnsafeMutablePointer<Bool>
    private var isPedalDown = false

    /// Of the main thread, for the audio thread.
    private let settings = OSAllocatedUnfairLock(uncheckedState: ())
    private let pendingLevels: UnsafeMutablePointer<Float>
    private var pendingKeyboard = Keyboard()
    private var hasPendingKeyboard = true
    private let wantsRelease = Atomic<Bool>(false)

    /// Of the audio thread, for the window: the keys that are down, a bit each, the last velocity, and the last thing moved besides the keys.
    private let lowKeys = Atomic<UInt64>(0), highKeys = Atomic<UInt64>(0)
    private let velocity = Atomic<Int>(-1), moved = Atomic<Int>(-1)

    init(renderer: SamplerRenderer) {
        self.renderer = renderer
        func make<Value>(_ count: Int, _ value: Value) -> UnsafeMutablePointer<Value> {
            let pointer = UnsafeMutablePointer<Value>.allocate(capacity: count)
            pointer.initialize(repeating: value, count: count)
            return pointer
        }
        list = AudioBufferList.allocate(maximumBuffers: Self.mostChannels)
        levels = make(128, 0)
        pendingLevels = make(128, 0)
        sounding = make(128, -1)
        pedalled = make(128, false)
        for (index, level) in pendingKeyboard.levels.enumerated() { pendingLevels[index] = level }
    }

    deinit {
        free(list.unsafeMutablePointer)
        levels.deallocate()
        pendingLevels.deallocate()
        sounding.deallocate()
        pedalled.deallocate()
    }

    // MARK: Main thread

    /// The DAW's own "Reset": nothing goes on.
    func reset() {
        gate.withLock {
            guard isPrepared else { return }
            renderer.forgetEvents()
            forgetKeys()
        }
    }

    /// Before the DAW renders. The notes that were playing are over.
    func prepare(sampleRate: Double, speakers: [Speaker]) {
        gate.withLock {
            self.sampleRate = sampleRate
            self.speakers = speakers
            isPrepared = true
            prepareRenderer()
        }
    }

    /// The speakers of the sampler: the track of the DAW may have others.
    func setRoom(_ format: ChannelFormat) {
        gate.withLock {
            guard format != room else { return }
            room = format
            if isPrepared { prepareRenderer() }
        }
    }

    private func prepareRenderer() {
        renderer.prepare(sampleRate: sampleRate, map: Self.map(room, to: speakers), layout: SurroundLayout(room), speakers: room.speakers)
        forgetKeys()
    }

    var currentRate: Double { gate.withLock { sampleRate } }
    var currentSpeakers: [Speaker] { gate.withLock { speakers } }

    /// The speakers the sampler has for a track of the DAW, as long as the user doesn't choose others: as many as it can use.
    static func format(for speakers: [Speaker]) -> ChannelFormat {
        SurroundLayout.formats.filter { Set($0.speakers).isSubset(of: speakers) }.max { $0.channelCount < $1.channelCount } ?? .stereo
    }

    /// From the speakers of the sampler to the channels of the track, in their order there. Those that the track doesn't have go to others, as with "Convert to".
    static func map(_ room: ChannelFormat, to speakers: [Speaker]) -> ChannelMap {
        let wanted = Set(speakers)
        if wanted.count == speakers.count, let format = ChannelFormat.allCases.first(where: { $0.speakers.count == speakers.count && Set($0.speakers) == wanted }) {
            let gains = ChannelMap.converting(room, to: format).gains
            return ChannelMap(gains: speakers.map { gains[format.speakers.firstIndex(of: $0)!] })
        }
        return ChannelMap(gains: speakers.map { speaker in room.speakers.map { $0 == speaker ? 1 : 0 } })
    }

    func setOffline(_ isOffline: Bool) {
        offline.store(isOffline, ordering: .relaxed)
        renderer.recorder?.setOn(!isOffline)
    }

    func setKeyboard(_ new: Keyboard) {
        settings.withLock {
            guard new != pendingKeyboard else { return }
            pendingKeyboard = new
            for index in 0..<128 { pendingLevels[index] = new.levels[index] }
            hasPendingKeyboard = true
        }
    }

    /// The keys that are held are forgotten: `SamplerRenderer.Event.releaseAll` ends their notes.
    func releaseKeys() { wantsRelease.store(true, ordering: .releasing) }

    /// The DAW has asked for some sound lately.
    var isRendering: Bool { SamplerLink.seconds(from: lastRender.load(ordering: .relaxed), to: SamplerLink.now) < 0.3 }

    /// While the DAW doesn't render, a plug-in turned off for instance: the LFOs go on for the window, and what was taken out is let go of.
    func idle(_ seconds: Double) {
        guard !isRendering else { return }
        _ = gate.withLockIfAvailable {
            if renderer.hasNotes { renderer.forgetEvents() }
            renderer.idle(seconds)
        }
    }

    func idleSources(_ seconds: Double) {
        guard !isRendering else { return }
        _ = gate.withLockIfAvailable { renderer.idleSources(seconds) }
    }

    var pressedNotes: Set<Int> {
        let low = lowKeys.load(ordering: .relaxed), high = highKeys.load(ordering: .relaxed)
        guard low | high != 0 else { return [] }
        return Set((0..<128).filter { ($0 < 64 ? low >> UInt64($0) : high >> UInt64($0 - 64)) & 1 != 0 })
    }

    /// From 0 to 1, before the curve. nil before the first note.
    var lastVelocity: Double? {
        let value = velocity.load(ordering: .relaxed)
        return value < 0 ? nil : Double(value) / 127
    }

    var lastMoved: SamplerMIDISource? {
        switch moved.load(ordering: .relaxed) {
        case 0...127: .controller(moved.load(ordering: .relaxed))
        case 128: .bend
        case 129: .pressure
        case 130: .keyPressure
        default: nil
        }
    }

    // MARK: Audio thread

    /// In place of what the outputs have. `messages` in the order of their frames.
    func render(_ outputs: UnsafePointer<UnsafeMutablePointer<Float>>, channels: Int, frames: Int, messages: UnsafeBufferPointer<Message>) {
        lastRender.store(SamplerLink.now, ordering: .relaxed)
        if offline.load(ordering: .relaxed) { gate.lock() } else if !gate.lockIfAvailable() {
            // It has just come back, while the main thread was at it: one block.
            for channel in 0..<channels { outputs[channel].update(repeating: 0, count: frames) }
            return
        }
        defer { gate.unlock() }
        guard isPrepared else {
            for channel in 0..<channels { outputs[channel].update(repeating: 0, count: frames) }
            return
        }
        renderer.catchUp(waits: offline.load(ordering: .relaxed))
        takeKeyboard()
        let channels = min(channels, Self.mostChannels)
        list.unsafeMutablePointer.pointee.mNumberBuffers = UInt32(channels)
        var start = 0, next = 0
        repeat {
            while next < messages.count, messages[next].frame <= start {
                play(messages[next])
                next += 1
            }
            let end = next < messages.count ? min(frames, messages[next].frame) : frames
            if end > start {
                for channel in 0..<channels {
                    list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32((end - start) * MemoryLayout<Float>.stride), mData: outputs[channel] + start)
                }
                renderer.render(end - start, list)
            }
            start = end
        } while start < frames
        // Said for after the last frame.
        while next < messages.count {
            play(messages[next])
            next += 1
        }
        // Held, their keys would have to be pressed twice to play again (`SamplerModel.soundEnded`).
        if holdsNotes, !renderer.hasNotes { forgetKeys() }
        showKeys()
    }

    private func takeKeyboard() {
        _ = settings.withLockIfAvailable {
            guard hasPendingKeyboard else { return }
            hasPendingKeyboard = false
            levels.update(from: pendingLevels, count: 128)
            if holdsNotes, !pendingKeyboard.holdsNotes { releaseAll() }
            if usesPedal, !pendingKeyboard.usesPedal { movePedal(isDown: false) }
            (transposition, holdsNotes, usesPedal, tracks) = (pendingKeyboard.transposition, pendingKeyboard.holdsNotes, pendingKeyboard.usesPedal, pendingKeyboard.tracks)
        }
        if wantsRelease.exchange(false, ordering: .acquiring) { forgetKeys() }
    }

    private func play(_ message: Message) {
        let first = Int(message.first & 0x7F), second = Int(message.second & 0x7F)
        switch message.status >> 4 {
        case 0x9 where second > 0:
            velocity.store(second, ordering: .relaxed)
            press(first, level: levels[second])
        case 0x9, 0x8: if isPedalDown, sounding[first] >= 0 { pedalled[first] = true } else if !holdsNotes { stop(first) }
        // All sound off, all notes off.
        case 0xB where first == 120 || first == 123: releaseAll()
        case 0xB where first < 120:
            move(first, to: Double(second) / 127)
            if first == 64, usesPedal { movePedal(isDown: second >= 64) }
        case 0xE:
            let value = second << 7 | first
            move(128, to: value <= 8192 ? Double(value) / 16384 : 0.5 + Double(value - 8192) / 16382)
        case 0xD: move(129, to: Double(first) / 127)
        case 0xA:
            renderer.inputs[SamplerInputs.place(ofKey: sounding[first] >= 0 ? sounding[first] : first + transposition)] = Double(second) / 127
            moved.store(130, ordering: .relaxed)
        default: break
        }
    }

    /// The places of the controllers, the bend and the pressure in `SamplerInputs`.
    private func move(_ place: Int, to value: Double) {
        renderer.inputs[place] = value
        moved.store(place, ordering: .relaxed)
    }

    private func press(_ note: Int, level: Float) {
        pedalled[note] = false
        if sounding[note] >= 0 {
            stop(note)
            if holdsNotes { return }
        }
        let sound = note + transposition
        // Transposed past the last key there is.
        guard (0...127).contains(sound) else { return }
        sounding[note] = sound
        renderer.inputs[SamplerInputs.place(ofKey: sound)] = 0
        if tracks != 0 { renderer.playNow(.press(note: sound, tracks: tracks, velocity: level)) }
    }

    private func stop(_ note: Int) {
        let sound = sounding[note]
        guard sound >= 0 else { return }
        sounding[note] = -1
        pedalled[note] = false
        // Transposed meanwhile, two keys may play the same.
        for other in 0..<128 where sounding[other] == sound { return }
        renderer.playNow(.release(note: sound))
    }

    private func movePedal(isDown: Bool) {
        isPedalDown = isDown
        guard !isDown else { return }
        for note in 0..<128 where pedalled[note] {
            pedalled[note] = false
            if !holdsNotes { stop(note) }
        }
    }

    private func releaseAll() {
        forgetKeys()
        renderer.playNow(.releaseAll)
    }

    private func forgetKeys() {
        for note in 0..<128 { (sounding[note], pedalled[note]) = (-1, false) }
    }

    private func showKeys() {
        var low: UInt64 = 0, high: UInt64 = 0
        for note in 0..<128 where sounding[note] >= 0 { if note < 64 { low |= 1 << UInt64(note) } else { high |= 1 << UInt64(note - 64) } }
        lowKeys.store(low, ordering: .relaxed)
        highKeys.store(high, ordering: .relaxed)
    }
}
