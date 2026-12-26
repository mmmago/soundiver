/// Files with more channels than the selected tracks can take.
struct ChannelShortage: Equatable, Sendable {
    let title: String
    let message: String

    /// nil when everything fits. `format` is what the files are converted to first, if they are.
    init?(files: [(name: String, channels: Int)], format: ChannelFormat? = nil, tracks: [SpotTrack]) {
        let files = files.map { (name: $0.name, channels: format?.channelCount ?? $0.channels) }
        let room = tracks.reduce(0) { $0 + $1.channels }
        let tooWide = files.filter { $0.channels > room }
        guard let first = tooWide.first, !tracks.isEmpty else { return nil }
        let roomText = room == 1 ? "1 channel" : "\(room) channels"
        title = tracks.count == 1 ? "“\(tracks[0].name)” only has \(roomText)" : "The \(tracks.count) selected tracks only have \(roomText)"
        let kept = room == 1 ? "Only the first channel" : "Only the first \(room) channels"
        message = tooWide.count == 1
            ? "“\(first.name)” has \(first.channels)\(format.map { " once converted to \($0.title)" } ?? ""). \(kept) will be spotted."
            : "\(tooWide.count) of the sounds have more. \(kept) of each will be spotted."
    }
}
