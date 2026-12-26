/// Which channels of the sampler go where on the track, on the audio thread. A speaker gets its own channel, as it is; those that the track doesn't have are left out: a stereo track gets L and R
/// of a sampler in 5.1. Only a mono track gets all of them, as with "Convert to" mono.
final class HostLevels: @unchecked Sendable {
    private static let channels = SurroundLayout.mostChannels, mostOutputs = 64
    /// The number of the speaker of each output, -1 past the last one.
    private let outputs: UnsafeMutablePointer<Int>
    /// For each format of the sampler, its speakers as `SamplerLink` writes them, and the level of each of its channels in mono.
    private let formats: UnsafeMutablePointer<UInt64>
    private let folds: UnsafeMutablePointer<Float>
    private var isMono = false

    init() {
        let all = SurroundLayout.formats
        outputs = .allocate(capacity: Self.mostOutputs)
        outputs.initialize(repeating: -1, count: Self.mostOutputs)
        formats = .allocate(capacity: all.count)
        folds = .allocate(capacity: all.count * Self.channels)
        folds.initialize(repeating: 0, count: all.count * Self.channels)
        for (index, format) in all.enumerated() {
            (formats + index).initialize(to: SamplerLink.packed(format.speakers))
            for (channel, gain) in ChannelMap.converting(format, to: .mono).gains[0].enumerated() { folds[index * Self.channels + channel] = gain }
        }
    }

    deinit {
        outputs.deallocate()
        formats.deallocate()
        folds.deallocate()
    }

    /// Not while it renders.
    func setSpeakers(_ speakers: [Speaker]) {
        for output in 0..<Self.mostOutputs { outputs[output] = output < speakers.count ? speakers[output].rawValue : -1 }
        isMono = speakers.count == 1
    }

    func level(_ packed: UInt64, _ output: Int, _ channel: Int) -> Float {
        guard output < Self.mostOutputs else { return 0 }
        if isMono {
            for index in 0..<SurroundLayout.formats.count where formats[index] == packed { return folds[index * Self.channels + channel] }
            return 0
        }
        let speaker = Self.speaker(packed, channel)
        guard speaker != 255, outputs[output] >= 0 else { return 0 }
        if speaker == outputs[output] { return 1 }
        // Ls of 5.1 and Lrs of 7.1 are the same corner of the room, unless both are there.
        return Self.corner(speaker) == outputs[output] && !Self.has(packed, outputs[output]) ? 1 : 0
    }

    private static func speaker(_ packed: UInt64, _ channel: Int) -> Int { Int(UInt8(truncatingIfNeeded: packed >> UInt64(channel * 8))) }
    private static func has(_ packed: UInt64, _ speaker: Int) -> Bool {
        for channel in 0..<channels where Self.speaker(packed, channel) == speaker { return true }
        return false
    }

    /// The other name of a surround, -1 without any.
    private static func corner(_ speaker: Int) -> Int {
        switch speaker {
        case Speaker.leftSurround.rawValue: Speaker.leftRearSurround.rawValue
        case Speaker.rightSurround.rawValue: Speaker.rightRearSurround.rawValue
        case Speaker.leftRearSurround.rawValue: Speaker.leftSurround.rawValue
        case Speaker.rightRearSurround.rawValue: Speaker.rightSurround.rawValue
        default: -1
        }
    }
}
