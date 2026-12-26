import Foundation

/// The lamps of a level meter, one column per channel: its segments from the bottom up, then the clip lamp on top.
/// Like bulbs, each one lights up quickly and dies out more slowly: brightness 0 (off) to 1.
struct MeterLamps: Equatable {
    /// Time constants of the fades, in seconds: on in about 60 ms, dark in about 350 ms.
    static let warming = 0.012, cooling = 0.07

    private(set) var brightness: [[Double]] = []

    /// Nothing moves any more once it's silent: every segment is off, and the clip lamp too, or still on.
    var areSettled: Bool { brightness.allSatisfy { $0.dropLast().allSatisfy { $0 == 0 } && ($0.last ?? 0).remainder(dividingBy: 1) == 0 } }

    /// Which lamps of a channel are on: the segments up to its level, the one of its held peak, and the clip lamp.
    /// The segments share the scale evenly, from silence to full scale; one is on once the level is in it.
    static func lit(_ channel: LevelMeterState.Channel, segments: Int) -> [Bool] {
        let silence = LevelMeterState.silence, step = -silence / Double(segments)
        let held = channel.held > silence ? (Int(((channel.held - silence) / step).rounded(.up)) - 1).clamped(0, segments - 1) : nil
        let lit: [Bool] = (0..<segments).map { index in channel.level > silence + Double(index) * step || index == held }
        return lit + [channel.hasClipped]
    }

    /// The lamps move towards `lit` over `elapsed` seconds. Another shape starts again from dark.
    mutating func update(lit: [[Bool]], elapsed: Double) {
        if brightness.map(\.count) != lit.map(\.count) { brightness = lit.map { Array(repeating: 0, count: $0.count) } }
        let warm = 1 - exp(-elapsed / Self.warming), cool = 1 - exp(-elapsed / Self.cooling)
        for column in lit.indices {
            for row in lit[column].indices {
                let current = brightness[column][row], target = lit[column][row] ? 1.0 : 0
                var next = current + (target - current) * (target > current ? warm : cool)
                if abs(next - target) < 0.005 { next = target }
                brightness[column][row] = next
            }
        }
    }
}
