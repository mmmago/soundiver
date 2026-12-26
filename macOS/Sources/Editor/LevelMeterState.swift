import Foundation

/// The levels of a meter, in decibels, one per channel: they rise at once and fall slowly.
struct LevelMeterState: Equatable {
    struct Channel: Equatable {
        var level = LevelMeterState.silence
        /// The highest level of the last moments.
        var held = LevelMeterState.silence
        var heldFor = 0.0
        /// Stays until the next playback, or a click on it.
        var hasClipped = false
    }

    static let silence = -60.0
    /// From green to orange, and from orange to red.
    static let orange = -12.0, red = -3.0
    private static let fall = 24.0, hold = 1.5

    private(set) var channels: [Channel] = []

    var isSilent: Bool { channels.allSatisfy { $0.level <= Self.silence && $0.held <= Self.silence } }
    var hasClipped: Bool { channels.contains(where: \.hasClipped) }
    var loudest: Double { channels.map(\.level).max() ?? Self.silence }

    mutating func reset(channels count: Int) { channels = .init(repeating: Channel(), count: count) }
    /// The sound stopped: every level and held peak drops to silence at once. The clip lamps stay.
    mutating func cut() {
        for index in channels.indices {
            channels[index].level = Self.silence
            channels[index].held = Self.silence
        }
    }

    mutating func clearClipping() { for index in channels.indices { channels[index].hasClipped = false } }

    /// `peaks` has the loudest sample of each channel since the last update, 1 being full scale.
    mutating func update(peaks: [Float], elapsed: Double) {
        for index in channels.indices {
            let asked = peaks.indices.contains(index) ? Double(peaks[index]) : 0
            // Whatever a plugin gives, the level is one that can be drawn.
            let peak = asked.isNaN ? 0 : min(asked, 1000)
            let new = peak > 0 ? max(Self.silence, 20 * log10(peak)) : Self.silence
            var channel = channels[index]
            channel.level = max(new, channel.level - Self.fall * elapsed, Self.silence)
            channel.heldFor += elapsed
            if channel.level >= channel.held {
                channel.held = channel.level
                channel.heldFor = 0
            } else if channel.heldFor > Self.hold {
                channel.held = max(channel.level, channel.held - Self.fall * elapsed)
            }
            if peak > 1 { channel.hasClipped = true }
            channels[index] = channel
        }
    }
}
