/// What `PanKnob` does to a sound with two channels: its width, then its pan.
struct StereoImage: Equatable, Sendable {
    var pan = StereoPan()
    var width = StereoWidth()

    /// `map`, whose outputs are the channels of the sound, with both when it has two. A solo comes between them: it keeps channels of the
    /// widened sound, which each have some of the other.
    func applied(to map: ChannelMap, solo: ChannelSolo? = nil) -> ChannelMap {
        let widened = width.applied(to: map)
        return pan.applied(to: solo?.isolating(widened) ?? widened)
    }
}
