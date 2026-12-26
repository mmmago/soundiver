import Synchronization

/// The memory that the app's sampler shares with the Host plug-ins, whatever the DAW and its process: what is heard of each track and of the master, for the last second or so, and what
/// it is. Only one writes: the sampler of the app. It's there until the Mac restarts, whichever of them came first.
final class SamplerLink: @unchecked Sendable {
    /// The places of the header, 8 bytes each. The times are those of `mach_absolute_time`.
    enum Field: Int {
        /// `Double`, and a byte for each channel: its speaker, or 255.
        case sampleRate, speakers
        /// One more each time the engine starts: what was written before isn't followed by what comes.
        case epoch
        /// The first frame of what is being written: before it, the memory still has something older.
        case start
        /// In frames since the memory is there, and when that was written.
        case written, writeTime
        /// How many frames the sampler renders at once.
        case blockSize
        /// When a Host has last read anything, and one of the tracks.
        case readTime, trackReadTime
        case count
    }

    static let strips = SamplerRenderer.stripCount, channels = SurroundLayout.mostChannels
    /// A power of 2.
    static let capacity = 1 << 16
    /// What a name takes, in UTF-8.
    static let nameBytes = 64
    private static let nameWords = nameBytes / 8
    private static let headerBytes = 4096
    private static let bytes = headerBytes + strips * channels * capacity * MemoryLayout<Float>.stride
    /// Its number changes with what is in the memory: at most 31 letters.
    static let defaultName = AppIdentity.samplerLink

    private let shared: SharedMemory
    private let words: UnsafeMutablePointer<Atomic<UInt64>>
    private let samples: UnsafeMutablePointer<Float>

    /// nil when the Mac refuses it. `name`: another one for the tests.
    init?(name: String = defaultName) {
        guard let shared = SharedMemory(name: name, bytes: Self.bytes) else { return nil }
        self.shared = shared
        // New, it's all zeros: that's what an atomic 0 is.
        words = shared.memory.assumingMemoryBound(to: Atomic<UInt64>.self)
        samples = (shared.memory + Self.headerBytes).assumingMemoryBound(to: Float.self)
    }

    static func remove(_ name: String) { SharedMemory.remove(name) }

    subscript(field: Field) -> UInt64 {
        get { words[field.rawValue].load(ordering: .acquiring) }
        set { words[field.rawValue].store(newValue, ordering: .releasing) }
    }

    func buffer(_ strip: Int, _ channel: Int) -> UnsafeMutablePointer<Float> { samples + (strip * Self.channels + channel) * Self.capacity }

    // MARK: Time

    static var now: UInt64 { SharedMemory.now }

    /// Without going under 0: another core may be a little ahead.
    static func seconds(from time: UInt64, to now: UInt64) -> Double { now > time ? Double(now - time) / SharedMemory.ticksPerSecond : 0 }

    /// It was read, or written, just now.
    func isRecent(_ field: Field, within seconds: Double, now: UInt64 = SamplerLink.now) -> Bool {
        let time = self[field]
        return time != 0 && Self.seconds(from: time, to: now) < seconds
    }

    // MARK: Names

    /// The sound of each track as shown, "" without any. One read while it's written is only wrong until the next time.
    func setName(_ name: String, of strip: Int) {
        var bytes = Array(name.utf8.prefix(Self.nameBytes))
        // Not in the middle of a letter.
        while !bytes.isEmpty, String(validating: bytes, as: UTF8.self) == nil { bytes.removeLast() }
        bytes += Array(repeating: 0, count: Self.nameBytes - bytes.count)
        for word in 0..<Self.nameWords {
            let value = (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[word * 8 + $1]) << UInt64($1 * 8) }
            words[Self.nameWord(strip) + word].store(value, ordering: .relaxed)
        }
    }

    func name(of strip: Int) -> String {
        let bytes = (0..<Self.nameWords).flatMap { word -> [UInt8] in
            let value = words[Self.nameWord(strip) + word].load(ordering: .relaxed)
            return (0..<8).map { UInt8(truncatingIfNeeded: value >> UInt64($0 * 8)) }
        }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func nameWord(_ strip: Int) -> Int { 16 + strip * nameWords }

    // MARK: Speakers

    static func packed(_ speakers: [Speaker]) -> UInt64 {
        (0..<channels).reduce(0) { $0 | UInt64(speakers.indices.contains($1) ? UInt8(speakers[$1].rawValue) : 255) << UInt64($1 * 8) }
    }

    static func speakers(_ packed: UInt64) -> [Speaker] {
        (0..<channels).compactMap { Speaker(rawValue: Int(UInt8(truncatingIfNeeded: packed >> UInt64($0 * 8)))) }
    }
}
