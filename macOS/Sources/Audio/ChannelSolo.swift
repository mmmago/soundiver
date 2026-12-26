/// One or more channels of the sound heard alone, for listening: never written. Spotted alone only with "Only spot soloed channel" (`AudioSettings.spottedChannels`).
struct ChannelSolo: Equatable, Sendable {
    /// Among the channels shown, after "Convert to" and MS.
    let channels: Set<Int>
    /// The outputs of the interface they go to, from 0. nil: where each is heard anyway ("solo in place").
    let outputs: [Int]?

    /// The same channels, with all but the soloed ones silent.
    func isolating(_ map: ChannelMap) -> ChannelMap {
        ChannelMap(gains: map.gains.enumerated().map { index, levels in
            channels.contains(index) ? levels : levels.map { _ in 0 }
        })
    }

    /// From the channels to the outputs: `routed` in place, or else only the soloed channels, at full level, on each of `outputs`.
    func routing(_ routed: ChannelMap, channels: Int, outputs count: Int) -> ChannelMap {
        guard let outputs else { return routed }
        let targets = Set(outputs.filter { $0 < count })
        // An output the interface doesn't have: in place rather than silent.
        guard !targets.isEmpty else { return routed }
        return ChannelMap(gains: (0..<count).map { output in
            (0..<channels).map { targets.contains(output) && self.channels.contains($0) ? 1 : 0 }
        })
    }
}
