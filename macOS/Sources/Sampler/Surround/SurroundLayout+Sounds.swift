extension SurroundLayout {
    /// The first of `formats` that has all the channels of these sounds: at least as many as the one that has the most. In stereo without any.
    static func format(for sounds: [SampleData]) -> ChannelFormat {
        let sides = Set(sounds.filter { $0.channelCount > 2 }.flatMap(\.sources)), hasLFE = sounds.contains(where: \.hasLFE)
        guard !sides.isEmpty else { return .stereo }
        return formats.first { format in sides.isSubset(of: format.speakers.compactMap(SurroundSourceID.Side.init)) && (!hasLFE || format.speakers.contains(.lfe)) } ?? .surround71
    }
}
