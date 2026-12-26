import Synchronization

/// The app's side of `SamplerLink`, on the audio thread of its sampler. While a Host plug-in reads it, the sampler isn't heard from the app too.
final class SamplerLinkWriter: @unchecked Sendable {
    let link: SamplerLink
    private var written = 0
    /// Of the block under way.
    private var offset = 0
    private(set) var isReceived = false
    /// One of the tracks is read, not only the master.
    private(set) var sendsTracks = false

    /// Where each track is in the mixer, a byte each: a Host's "Track 3" is the third one there, whatever its index.
    private let places = Atomic<UInt64>((0..<8).reduce(0) { $0 | UInt64($1) << UInt64($1 * 8) })

    /// A Host that hasn't read for this long is gone, or its DAW doesn't run it any more.
    static let patience = 0.5

    init(_ link: SamplerLink) {
        self.link = link
        written = Int(link[.written])
    }

    /// The tracks from left to right in the mixer.
    func setOrder(_ order: [Int]) {
        places.store(order.enumerated().reduce(0) { $0 | UInt64($1.offset) << UInt64($1.element * 8) }, ordering: .relaxed)
    }

    /// The strip of the memory for a track, or the master.
    private func place(of strip: Int) -> Int { strip < SamplerRenderer.trackCount ? Int(UInt8(truncatingIfNeeded: places.load(ordering: .relaxed) >> UInt64(strip * 8))) : strip }

    /// Before rendering starts.
    func prepare(sampleRate: Double, speakers: [Speaker]) {
        link[.sampleRate] = sampleRate.bitPattern
        link[.speakers] = SamplerLink.packed(speakers)
        link[.start] = UInt64(written)
        link[.epoch] += 1
    }

    func begin() {
        let now = SamplerLink.now
        let wasReceived = isReceived
        isReceived = link.isRecent(.readTime, within: Self.patience, now: now)
        if isReceived, !wasReceived {
            link[.start] = UInt64(written)
            link[.epoch] += 1
        }
        sendsTracks = isReceived && link.isRecent(.trackReadTime, within: Self.patience, now: now)
        offset = 0
    }

    func write(_ buffers: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, channels: Int, strip: Int, _ count: Int) {
        guard isReceived else { return }
        let start = (written + offset) & (SamplerLink.capacity - 1), first = min(count, SamplerLink.capacity - start), strip = place(of: strip)
        for channel in 0..<channels {
            let ring = link.buffer(strip, channel)
            (ring + start).update(from: buffers[channel], count: first)
            if first < count { ring.update(from: buffers[channel] + first, count: count - first) }
        }
    }

    func advance(_ count: Int) { offset += count }

    /// Not told when nothing was written: a Host waits for the first block that was.
    func end(_ frames: Int) {
        guard isReceived else { return }
        written += frames
        link[.blockSize] = UInt64(frames)
        link[.written] = UInt64(written)
        link[.writeTime] = SamplerLink.now
    }
}
