import Darwin
import Synchronization

/// Where what moves the controls (`SamplerSource`) has been lately, written by the audio thread every `step` frames (or by the main thread while the engine is stopped): what the controls they move show.
final class SamplerLFOTrace: @unchecked Sendable {
    static let step = 64
    /// Over half a second, even at 96 kHz: more than is read.
    static let length = 1024
    /// Each slot of each track, since the last note, then what a note reads of them as it starts.
    static let width = 2 * SamplerRenderer.trackCount * SamplerSource.slotCount

    private let values: UnsafeMutablePointer<Atomic<UInt32>>
    private let count = Atomic<Int>(0)
    /// How long a step is, in seconds. For the main thread.
    private(set) var interval = Double(step) / 48000

    init() {
        values = .allocate(capacity: Self.length * Self.width)
        // Every bit set: NaN.
        memset(values, 0xFF, Self.length * Self.width * MemoryLayout<Atomic<UInt32>>.stride)
    }

    deinit {
        values.deinitialize(count: Self.length * Self.width)
        values.deallocate()
    }

    static func place(_ slot: Int, ofTrack track: Int, isFree: Bool) -> Int { ((isFree ? SamplerRenderer.trackCount : 0) + track) * SamplerSource.slotCount + slot }

    /// Before rendering starts, never during. What was written stays: the LFOs go on.
    func prepare(sampleRate: Double) { interval = Double(Self.step) / sampleRate }

    /// On the audio thread, for each place, then `next`. NaN: it doesn't run.
    func write(_ value: Float, at place: Int) { values[(count.load(ordering: .relaxed) % Self.length) * Self.width + place].store(value.bitPattern, ordering: .relaxed) }
    func next() { count.add(1, ordering: .releasing) }

    /// How many steps were written.
    var written: Int { count.load(ordering: .acquiring) }
    /// One of the last `length` steps.
    func value(_ step: Int, at place: Int) -> Float { step < 0 ? .nan : Float(bitPattern: values[(step % Self.length) * Self.width + place].load(ordering: .relaxed)) }
}
