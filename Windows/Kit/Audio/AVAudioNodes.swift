import Foundation
import SDPlatform
import Synchronization

/// The buffers of a block, one for each channel.
typealias Channels = UnsafeMutableBufferPointer<UnsafeMutablePointer<Float>>

public final class AVAudioTime: NSObject, @unchecked Sendable {
    public let sampleTime: AVAudioFramePosition
    public let sampleRate: Double
    public var isSampleTimeValid: Bool { true }
    public init(sampleTime: AVAudioFramePosition, atRate rate: Double) { self.sampleTime = sampleTime; sampleRate = rate }
}

/// Buffers for the audio thread, made before it starts.
final class Scratch: @unchecked Sendable {
    let channels: Channels
    let frames: Int
    private let memory: UnsafeMutablePointer<Float>
    init(channels count: Int, frames: Int) {
        self.frames = frames
        let each = (frames + 15) & ~15
        memory = .allocate(capacity: max(1, each * count))
        memory.initialize(repeating: 0, count: max(1, each * count))
        channels = .allocate(capacity: max(1, count))
        for channel in 0..<count { channels.initializeElement(at: channel, to: memory + channel * each) }
        if count == 0 { channels.initializeElement(at: 0, to: memory) }
        self.count = count
    }
    let count: Int
    func clear(_ frames: Int) { for channel in 0..<count { memset(channels[channel], 0, frames * 4) } }
    deinit { channels.deallocate(); memory.deallocate() }
}

/// What is under a node of `AVAudioEngine`: each asks the one before it for what it plays, on the thread of the sound.
public class AVAudioNode: NSObject, @unchecked Sendable {
    public internal(set) weak var engine: AVAudioEngine?
    /// What it's fed with, and in which format. Only changed while the engine is stopped.
    var source: AVAudioNode?
    var inputFormat: AVAudioFormat?
    var outputFormat: AVAudioFormat?
    /// Those after it, for how late it's heard.
    weak var target: AVAudioNode?
    /// The frames of its own rate that it has read ahead of what it gives.
    var lead: Double { 0 }

    public func outputFormat(forBus bus: Int) -> AVAudioFormat { outputFormat ?? .buffers(48000, 2) }
    public func inputFormat(forBus bus: Int) -> AVAudioFormat { inputFormat ?? .buffers(48000, 2) }

    /// Before the sound starts, on the main thread. `frames`: the most it's asked for at once.
    func prepare(frames: Int) {}
    /// On the thread of the sound: fills `frames` of `output`.
    func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) { silence(output, frames) }
    final func silence(_ output: Channels, _ frames: Int, from: Int = 0) { for channel in 0..<outputCount { memset(output[channel] + from, 0, frames * 4) } }
    final func pull(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        if let source { source.render(output, frames, time) } else { for channel in 0..<inputCount { memset(output[channel], 0, frames * 4) } }
    }
    final var outputCount: Int { Int(outputFormat?.channelCount ?? 0) }
    final var inputCount: Int { Int(inputFormat?.channelCount ?? 0) }
}

public enum AVAudioPlayerNodeCompletionCallbackType: Int, Sendable { case dataConsumed, dataRendered, dataPlayedBack }

public final class AVAudioPlayerNode: AVAudioNode, @unchecked Sendable {
    private struct Block { let buffer: AVAudioPCMBuffer; let kind: AVAudioPlayerNodeCompletionCallbackType; let done: (@Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void)? }
    private struct Queue { var blocks: [Block] = []; var next = 0; var frame = 0; var isPlaying = false; var played: Int64 = 0 }
    /// Taken by the thread of the sound too, never for longer than it takes to add a block.
    private let lock = NSLock()
    private var queue = Queue()
    private static let callbacks = DispatchQueue(label: "Soundiver.player.done", qos: .userInteractive)

    public var isPlaying: Bool { lock.withLock { queue.isPlaying } }
    public func play() { lock.withLock { queue.isPlaying = true } }
    public func pause() { lock.withLock { queue.isPlaying = false } }
    /// Those that wait are given back, as if they had been played.
    public func stop() {
        lock.lock()
        let left = Array(queue.blocks[queue.next...])
        queue = Queue()
        lock.unlock()
        for block in left { Self.tell(block.done, block.kind) }
    }
    private static func tell(_ done: (@Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void)?, _ kind: AVAudioPlayerNodeCompletionCallbackType) {
        guard let done else { return }
        let work: @Sendable () -> Void = { done(kind) }
        callbacks.async(execute: work)
    }
    public func scheduleBuffer(_ buffer: AVAudioPCMBuffer, completionHandler: (@Sendable () -> Void)? = nil) {
        var done: (@Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void)?
        if let completionHandler { done = { _ in completionHandler() } }
        let block = Block(buffer: buffer, kind: .dataConsumed, done: done)
        lock.withLock { queue.blocks.append(block) }
    }
    /// The samples are read where they are, when they're played.
    public func scheduleBuffer(_ buffer: AVAudioPCMBuffer, completionCallbackType kind: AVAudioPlayerNodeCompletionCallbackType,
                               completionHandler: (@Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void)? = nil) {
        lock.withLock { queue.blocks.append(Block(buffer: buffer, kind: kind, done: completionHandler)) }
    }

    private var rate: Double { outputFormat?.sampleRate ?? 48000 }
    /// nil while nothing plays.
    public var lastRenderTime: AVAudioTime? {
        guard let engine, engine.isRunning else { return nil }
        return lock.withLock { AVAudioTime(sampleTime: queue.played, atRate: rate) }
    }
    /// Counted from `play`, without what the nodes after it have only read ahead.
    public func playerTime(forNodeTime time: AVAudioTime) -> AVAudioTime? {
        guard isPlaying else { return nil }
        return AVAudioTime(sampleTime: max(0, time.sampleTime - Int64(ahead)), atRate: rate)
    }
    private var ahead: Double {
        var frames = 0.0, node = target, share = 1.0
        while let next = node {
            frames += next.lead * share
            // What comes after a node that changes the rate counts in its own frames.
            if let input = next.inputFormat, let output = next.outputFormat, output.sampleRate > 0 { share *= input.sampleRate / output.sampleRate }
            node = next.target
        }
        return frames
    }

    override func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        lock.lock()
        guard queue.isPlaying else { lock.unlock(); return silence(output, frames) }
        var done = 0
        while done < frames, queue.next < queue.blocks.count {
            let block = queue.blocks[queue.next], length = Int(block.buffer.frameLength), count = min(frames - done, length - queue.frame)
            if count > 0, let samples = block.buffer.floatChannelData {
                let given = Int(block.buffer.format.channelCount)
                for channel in 0..<outputCount {
                    if channel < given { (output[channel] + done).update(from: samples[channel] + queue.frame, count: count) } else { memset(output[channel] + done, 0, count * 4) }
                }
                done += count
                queue.frame += count
            }
            guard queue.frame >= length else { continue }
            queue.next += 1
            queue.frame = 0
            if let finished = block.done {
                let kind = block.kind
                if kind == .dataPlayedBack {
                    let wait = ahead / rate + (engine?.latency ?? 0)
                    Self.callbacks.asyncAfter(deadline: .now() + wait) { finished(kind) }
                } else { Self.callbacks.async { finished(kind) } }
            }
        }
        // The blocks played are let go of now and then, a few at a time.
        if queue.next > 16 { queue.blocks.removeFirst(queue.next); queue.next = 0 }
        queue.played += Int64(frames)
        lock.unlock()
        if done < frames { silence(output, frames - done, from: done) }
    }
}

public typealias AVAudioSourceNodeRenderBlock = (UnsafeMutablePointer<ObjCBool>, UnsafePointer<AudioTimeStamp>, AVAudioFrameCount, UnsafeMutablePointer<AudioBufferList>) -> OSStatus

public final class AVAudioSourceNode: AVAudioNode, @unchecked Sendable {
    private let block: AVAudioSourceNodeRenderBlock
    private let list: UnsafeMutableAudioBufferListPointer
    public init(format: AVAudioFormat, renderBlock: @escaping AVAudioSourceNodeRenderBlock) {
        block = renderBlock
        list = AudioBufferList.allocate(maximumBuffers: Int(format.channelCount))
        super.init()
        outputFormat = format
    }
    deinit { free(list.unsafeMutablePointer) }
    override func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        for channel in 0..<list.count { list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: output[channel]) }
        var isSilent = ObjCBool(false)
        if block(&isSilent, time, AVAudioFrameCount(frames), list.unsafeMutablePointer) != noErr { silence(output, frames) }
    }
}

/// A setting that the main thread changes and the thread of the sound reads.
final class Setting: Sendable {
    private let bits: Atomic<UInt32>
    init(_ value: Float) { bits = Atomic(value.bitPattern) }
    var value: Float { get { Float(bitPattern: bits.load(ordering: .relaxed)) } set { bits.store(newValue.bitPattern, ordering: .relaxed) } }
}
final class Switch: Sendable {
    private let state: Atomic<Bool>
    init(_ value: Bool) { state = Atomic(value) }
    var value: Bool { get { state.load(ordering: .relaxed) } set { state.store(newValue, ordering: .relaxed) } }
}

public class AVAudioUnit: AVAudioNode, @unchecked Sendable {
    private let bypassed = Switch(false)
    public var bypass: Bool { get { bypassed.value } set { bypassed.value = newValue } }
}

/// Like tape: faster is higher.
public final class AVAudioUnitVarispeed: AVAudioUnit, @unchecked Sendable {
    private let speed = Setting(1)
    /// 0.25 to 4 on the Mac.
    public var rate: Float { get { speed.value } set { speed.value = min(max(newValue, 0.05), 16) } }
    private var resampler: OpaquePointer?
    private var scratch: Scratch?
    private var current = 1.0
    private static let width = 16
    override var lead: Double { Double(Self.width + 2) }

    deinit { resampler.map(sd_resampler_release) }
    override func prepare(frames: Int) {
        resampler.map(sd_resampler_release)
        resampler = sd_resampler_create(Int32(inputCount), Int32(Self.width))
        scratch = Scratch(channels: inputCount, frames: 1024)
        current = bypass ? 1 : Double(rate)
    }
    override func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        guard let resampler, let scratch else { return silence(output, frames) }
        let wanted = bypass ? 1 : Double(rate)
        var done = 0
        withUnsafeTemporaryAllocation(of: UnsafeMutablePointer<Float>?.self, capacity: max(1, outputCount)) { places in
            while done < frames {
                // It glides from one speed to the next, a few frames at a time.
                let count = min(64, frames - done)
                if current != wanted { current = abs(current - wanted) < 1e-6 ? wanted : current + (wanted - current) * 0.5 }
                var needed = Int(sd_resampler_needs(resampler, current, Int32(count)))
                while needed > 0 {
                    let read = min(needed, scratch.frames)
                    pull(scratch.channels, read, time)
                    UnsafeRawPointer(scratch.channels.baseAddress!).withMemoryRebound(to: UnsafePointer<Float>?.self, capacity: inputCount) { sd_resampler_push(resampler, $0, Int32(read)) }
                    needed -= read
                }
                for channel in 0..<outputCount { places[channel] = output[channel] + done }
                let got = Int(sd_resampler_take(resampler, current, places.baseAddress!, Int32(count)))
                if got < count { silence(output, count - got, from: done + got) }
                done += count
            }
        }
    }
}

/// The pitch without the speed, and the speed without the pitch.
public final class AVAudioUnitTimePitch: AVAudioUnit, @unchecked Sendable {
    private let cents = Setting(0), speed = Setting(1)
    /// In cents.
    public var pitch: Float { get { cents.value } set { cents.value = min(max(newValue, -4800), 4800) } }
    public var rate: Float { get { speed.value } set { speed.value = min(max(newValue, 1.0 / 32), 32) } }
    /// Only for Apple's.
    public var overlap: Float = 8

    private var stretch: OpaquePointer?
    /// What was read and isn't heard yet: it's from there that it goes on when it stops being in the way.
    private var held: [ContiguousArray<Float>] = []
    private var first = 0, count = 0, capacity = 0
    private var isActive = false
    private var part = 0.0
    private var scratch: Scratch?, dry: Scratch?
    private let shownLead = Atomic<Int>(0)
    override var lead: Double { Double(shownLead.load(ordering: .relaxed)) }

    deinit { stretch.map(sd_stretch_release) }
    override func prepare(frames: Int) {
        stretch.map(sd_stretch_release)
        stretch = sd_stretch_create(Int32(inputCount), inputFormat?.sampleRate ?? 48000)
        capacity = max(1 << 17, frames * 40)
        held = (0..<inputCount).map { _ in ContiguousArray(repeating: 0, count: capacity) }
        first = 0; count = 0; part = 0
        isActive = false
        scratch = Scratch(channels: inputCount, frames: 1024)
        dry = Scratch(channels: inputCount, frames: max(frames, 1024))
        shownLead.store(0, ordering: .relaxed)
    }
    private func hold(_ wanted: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        guard let scratch else { return }
        if first + wanted > capacity {
            for channel in 0..<held.count { held[channel].withUnsafeMutableBufferPointer { memmove($0.baseAddress!, $0.baseAddress! + first, count * 4) } }
            first = 0
        }
        while count < min(wanted, capacity) {
            let read = min(scratch.frames, min(wanted, capacity) - count)
            pull(scratch.channels, read, time)
            for channel in 0..<held.count { held[channel].withUnsafeMutableBufferPointer { ($0.baseAddress! + first + count).update(from: scratch.channels[channel], count: read) } }
            count += read
        }
    }
    private func drop(_ frames: Int) { first += min(frames, count); count -= min(frames, count); if count == 0 { first = 0 } }
    /// The channels of what is held, `offset` frames after what is heard.
    private func withHeld(_ offset: Int, _ body: (UnsafePointer<UnsafePointer<Float>?>) -> Void) {
        withUnsafeTemporaryAllocation(of: UnsafePointer<Float>?.self, capacity: max(1, held.count)) { places in
            for channel in 0..<held.count { held[channel].withUnsafeBufferPointer { places[channel] = $0.baseAddress! + first + offset } }
            body(UnsafePointer(places.baseAddress!))
        }
    }

    override func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        guard let stretch else { return silence(output, frames) }
        let isWanted = !bypass && (pitch != 0 || rate != 1), speed = isWanted ? Double(rate) : 1
        if !isWanted, !isActive {
            if count == 0 { return pull(output, frames, time) }
            give(output, frames, time)
        } else {
            sd_stretch_set_semitones(stretch, isWanted ? Double(pitch) / 100 : 0)
            let lead = Int(sd_stretch_lead(stretch, speed))
            let wasActive = isActive
            if !isActive {
                hold(lead + 1, time)
                withHeld(0) { sd_stretch_start(stretch, $0, Int32(lead)) }
                ahead = lead
                isActive = true
                part = 0
            }
            part += Double(frames) * speed
            let read = Int(part)
            part -= Double(read)
            // What it's fed is always as far ahead of what is heard as when it started.
            hold(ahead + read, time)
            withHeld(ahead) { input in
                output.baseAddress!.withMemoryRebound(to: UnsafeMutablePointer<Float>?.self, capacity: outputCount) { sd_stretch_process(stretch, input, Int32(read), $0, Int32(frames)) }
            }
            if !isWanted || !wasActive, let dry {
                // In or out of the way: from one to the other, along the same frames.
                withHeld(0) { from in for channel in 0..<held.count { dry.channels[channel].update(from: from[channel]!, count: min(frames, count)) } }
                let step = 1 / Float(frames)
                for channel in 0..<outputCount {
                    let to = output[channel], from = dry.channels[channel]
                    for frame in 0..<frames {
                        let share = Float(frame + 1) * step, wet = isWanted ? share : 1 - share
                        to[frame] = to[frame] * wet + from[frame] * (1 - wet)
                    }
                }
                if !isWanted { isActive = false }
            }
            drop(read)
        }
        shownLead.store(count, ordering: .relaxed)
    }
    private var ahead = 0
    private func give(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        let kept = min(frames, count)
        withHeld(0) { from in for channel in 0..<held.count { output[channel].update(from: from[channel]!, count: kept) } }
        drop(kept)
        guard kept < frames else { return }
        withUnsafeTemporaryAllocation(of: UnsafeMutablePointer<Float>.self, capacity: max(1, outputCount)) { places in
            for channel in 0..<outputCount { places[channel] = output[channel] + kept }
            pull(places, frames - kept, time)
        }
    }
}

public final class AVAudioUnitEQFilterParameters: NSObject { public var bypass = true, frequency: Float = 1000, gain: Float = 0, bandwidth: Float = 1 }
/// Only its gain.
public final class AVAudioUnitEQ: AVAudioUnit, @unchecked Sendable {
    public let bands: [AVAudioUnitEQFilterParameters]
    private let decibels = Setting(0)
    /// -96 to 24 dB.
    public var globalGain: Float { get { decibels.value } set { decibels.value = min(max(newValue, -96), 24) } }
    private var level: Float?
    public init(numberOfBands: Int) { bands = (0..<numberOfBands).map { _ in AVAudioUnitEQFilterParameters() } }
    override func prepare(frames: Int) { level = nil }
    override func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        pull(output, frames, time)
        let goal = bypass ? 1 : Float(pow(10, Double(globalGain) / 20))
        ramp(output, frames, from: level ?? goal, to: goal)
        level = goal
    }
}
extension AVAudioNode {
    final func ramp(_ output: Channels, _ frames: Int, from: Float, to: Float) {
        if from == 1, to == 1 { return }
        let step = (to - from) / Float(max(1, frames))
        for channel in 0..<outputCount {
            let samples = output[channel]
            if step == 0 { for frame in 0..<frames { samples[frame] *= to } } else { for frame in 0..<frames { samples[frame] *= from + step * Float(frame + 1) } }
        }
    }
}

/// Its input's rate and channels become those of its output.
public final class AVAudioMixerNode: AVAudioNode, @unchecked Sendable {
    private let volume = Setting(1)
    public var outputVolume: Float { get { volume.value } set { volume.value = min(max(newValue, 0), 1) } }
    private var level: Float?
    private var resampler: OpaquePointer?
    private var scratch: Scratch?, rated: Scratch?
    private var ratio = 1.0
    override var lead: Double { resampler == nil ? 0 : 66 * max(1, ratio) }

    deinit { resampler.map(sd_resampler_release) }
    override func prepare(frames: Int) {
        level = nil
        resampler.map(sd_resampler_release)
        resampler = nil
        guard let from = inputFormat, let to = outputFormat else { return }
        ratio = from.sampleRate / to.sampleRate
        scratch = Scratch(channels: inputCount, frames: max(1024, frames))
        rated = Scratch(channels: inputCount, frames: max(1024, frames))
        if ratio != 1 { resampler = sd_resampler_create(Int32(inputCount), 64) }
    }
    override func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        guard let scratch, let rated, frames <= rated.frames else { return silence(output, frames) }
        if let resampler {
            var needed = Int(sd_resampler_needs(resampler, ratio, Int32(frames)))
            while needed > 0 {
                let read = min(needed, scratch.frames)
                pull(scratch.channels, read, time)
                UnsafeRawPointer(scratch.channels.baseAddress!).withMemoryRebound(to: UnsafePointer<Float>?.self, capacity: inputCount) { sd_resampler_push(resampler, $0, Int32(read)) }
                needed -= read
            }
            let got = rated.channels.baseAddress!.withMemoryRebound(to: UnsafeMutablePointer<Float>?.self, capacity: inputCount) { Int(sd_resampler_take(resampler, ratio, $0, Int32(frames))) }
            for channel in 0..<inputCount where got < frames { memset(rated.channels[channel] + got, 0, (frames - got) * 4) }
        } else { pull(rated.channels, frames, time) }
        for channel in 0..<outputCount {
            // A mono sound is on both sides.
            let from = inputCount == 1 && channel < 2 ? 0 : channel
            if from < inputCount { output[channel].update(from: rated.channels[from], count: frames) } else { memset(output[channel], 0, frames * 4) }
        }
        let goal = outputVolume
        ramp(output, frames, from: level ?? goal, to: goal)
        level = goal
    }
}

/// The device.
public final class AVAudioOutputNode: AVAudioNode, @unchecked Sendable {
    public override func outputFormat(forBus bus: Int) -> AVAudioFormat { engine?.deviceFormat ?? .buffers(0, 0) }
    override func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) { pull(output, frames, time) }
}
