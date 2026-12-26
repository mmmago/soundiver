/// What is done to the channels of a file before anything else: MS decoding, then the conversion to another format.
/// Heard, shown and spotted, never written in the sound file.
struct ChannelConversion: Equatable, Sendable {
    /// nil leaves the channels as they are.
    var format: ChannelFormat?
    /// Only for two channels: the first is the middle, the second the sides. They become left and right.
    var decodesMS = false
    /// What the file's channels are, when it says so (see `SourceLayout`). nil: judged by their number.
    var source: ChannelFormat?

    func map(from source: Int) -> ChannelMap {
        if decodesMS && source == 2 { return ChannelMap.midSideDecoding.followed(by: ChannelMap(converting: 2, layout: .stereo, to: format)) }
        return ChannelMap(converting: source, layout: self.source, to: format)
    }

    /// What the channels are once converted, when it's known: not only a guess from their number.
    func layout(from source: Int) -> ChannelFormat? {
        if let format { return format }
        if decodesMS && source == 2 { return .stereo }
        return self.source?.channelCount == source ? self.source : nil
    }

    /// The same, or else the usual format for that number of channels.
    func likelyLayout(from source: Int) -> ChannelFormat? { layout(from: source) ?? ChannelFormat.guess(channels: map(from: source).gains.count) }
}
