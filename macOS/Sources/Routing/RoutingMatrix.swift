import Foundation

/// Which outputs each channel of a format goes to, and how loud.
struct RoutingMatrix: Equatable, Codable, Sendable {
    struct Route: Hashable, Codable, Sendable {
        let channel: Int
        /// From 0.
        let output: Int
    }

    /// In decibels. A route that isn't there is silent.
    private(set) var levels: [Route: Double] = [:]
    /// Routes heard with their polarity inverted: the sides of Ambisonics decoded to stereo.
    private(set) var inverted: Set<Route> = []

    subscript(channel: Int, output: Int) -> Double? {
        get { levels[Route(channel: channel, output: output)] }
        set {
            levels[Route(channel: channel, output: output)] = newValue
            inverted.remove(Route(channel: channel, output: output))
        }
    }

    func isInverted(channel: Int, output: Int) -> Bool { inverted.contains(Route(channel: channel, output: output)) }

    init() {}

    /// Everything is heard on the two outputs, as it is once converted to stereo: without the LFE.
    init(foldingDown format: ChannelFormat, to pair: (left: Int, right: Int)) {
        let stereo = ChannelMap.converting(format, to: .stereo).gains
        // With a single output, both sides are added up in it.
        let sides = pair.left == pair.right ? [(pair.left, stereo[0].indices.map { (stereo[0][$0] + stereo[1][$0]) / 2 })]
                                            : [(pair.left, stereo[0]), (pair.right, stereo[1])]
        for (output, gains) in sides {
            for (channel, gain) in gains.enumerated() where abs(gain) > 0.0001 {
                let route = Route(channel: channel, output: output)
                levels[route] = (20 * log10(Double(abs(gain))) * 10).rounded() / 10
                if gain < 0 { inverted.insert(route) }
            }
        }
    }

    /// One output per channel, from the first one on.
    init(oneOutputEach format: ChannelFormat) {
        for channel in 0..<format.channelCount { self[channel, channel] = 0 }
    }

    /// Each speaker on the output for it, as the interface's speakers are set up in Audio MIDI Setup. nil when one of them, other than the
    /// LFE, has no output.
    init?(matching format: ChannelFormat, to outputs: [Speaker?]) {
        guard format.ambisonicOrder == nil, format.channelCount > 2 else { return nil }
        for (channel, speaker) in format.speakers.enumerated() {
            let output = outputs.firstIndex(of: speaker) ?? outputs.firstIndex { $0?.matchingKey == speaker.matchingKey }
            if let output { self[channel, output] = 0 } else if !speaker.isLFE { return nil }
        }
    }

    /// `gains[output][channel]`, up to the last output that gets something.
    func channelMap(channels: Int, outputs: Int) -> ChannelMap {
        let used = levels.keys.filter { $0.output < outputs }.map { $0.output + 1 }.max() ?? 0
        return ChannelMap(gains: (0..<max(used, min(2, outputs))).map { output in
            (0..<channels).map { channel in
                let level = self[channel, output].map { Float(pow(10, $0 / 20)) } ?? 0
                return isInverted(channel: channel, output: output) ? -level : level
            }
        })
    }

    private enum CodingKeys: String, CodingKey { case levels, inverted }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        levels = try container.decode([Route: Double].self, forKey: .levels)
        inverted = try container.decodeIfPresent(Set<Route>.self, forKey: .inverted) ?? []
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(levels, forKey: .levels)
        if !inverted.isEmpty { try container.encode(inverted, forKey: .inverted) }
    }
}
