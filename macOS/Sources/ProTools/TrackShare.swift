/// The channels of a file that go to one track.
struct TrackShare: Equatable, Sendable {
    let track: SpotTrack
    let channels: Range<Int>

    /// The first channels go to the first track, the next ones to the second… The tracks with nothing left for them are left out,
    /// and so are the channels that don't fit.
    static func shares(of channels: Int, on tracks: [SpotTrack]) -> [TrackShare] {
        var next = 0
        return tracks.compactMap { track in
            let end = min(next + track.channels, channels)
            defer { next = end }
            return next < end ? TrackShare(track: track, channels: next..<end) : nil
        }
    }

    /// "ch3" or "ch3-4", to tell the clips of one file apart.
    var label: String { channels.count == 1 ? "ch\(channels.upperBound)" : "ch\(channels.lowerBound + 1)-\(channels.upperBound)" }
}
