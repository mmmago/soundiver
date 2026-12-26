/// An audio track of Pro Tools.
struct SpotTrack: Equatable, Sendable {
    let name: String
    let id: String
    let channels: Int
    /// WAV channel mask. Without it, Pro Tools takes the channels of a surround file in its own order, where the second one is the center.
    let speakers: UInt32

    init(name: String, id: String, channels: Int, speakers: UInt32 = 0) {
        self.name = name
        self.id = id
        self.channels = channels
        self.speakers = speakers
    }

    /// nil when Soundiver doesn't know the format.
    init?(name: String, id: String, format: String) {
        guard let channels = Self.channelCount(of: format) else { return nil }
        self.init(name: name, id: id, channels: channels, speakers: Self.speakers(of: format))
    }

    private static func shortName(_ format: String) -> String { format.replacing("TFormat_", with: "").replacing("TF_", with: "") }

    private static func speakers(of format: String) -> UInt32 {
        switch shortName(format) {
        case "LCR": 0x7
        case "Quad": 0x33
        case "LCRS": 0x107
        case "5_0": 0x37
        case "5_1": 0x3F
        case "7_0": 0x637
        case "7_1": 0x63F
        case "5_0_4": 0x2D037
        case "5_1_4": 0x2D03F
        case "7_0_4": 0x2D637
        case "7_1_4": 0x2D63F
        default: 0
        }
    }

    /// "TFormat_7_1_4" → 12.
    static func channelCount(of format: String) -> Int? {
        let name = shortName(format)
        switch name {
        case "Mono": return 1
        case "Stereo", "Overhead": return 2
        case "LCR": return 3
        case "LCRS", "Quad": return 4
        default: break
        }
        if name.hasSuffix("Ambisonics"), let order = name.first?.wholeNumberValue { return (order + 1) * (order + 1) }
        let parts = name.replacing("_SDDS", with: "").split(separator: "_").map { Int($0) }
        return parts.count >= 2 && !parts.contains(nil) ? parts.compactMap { $0 }.reduce(0, +) : nil
    }
}
