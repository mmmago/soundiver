import Foundation

/// Where a channel of a format is heard. Ear level, then the top layer (heights) and the bottom one.
enum Speaker: Int, Codable, Sendable, CaseIterable {
    case mono, left, right, center, lfe, leftSurround, rightSurround
    case leftSideSurround, rightSideSurround, leftRearSurround, rightRearSurround, centerSurround
    case leftCenter, rightCenter, leftWide, rightWide, lfe2
    case topFrontLeft, topFrontCenter, topFrontRight, topSideLeft, topSideRight, topCenter, topRearLeft, topRearCenter, topRearRight
    case bottomFrontLeft, bottomFrontCenter, bottomFrontRight

    var title: String {
        switch self {
        case .mono: "Mono"
        case .left: "Left"
        case .right: "Right"
        case .center: "Center"
        case .lfe: "LFE"
        case .leftSurround: "Left Surround"
        case .rightSurround: "Right Surround"
        case .leftSideSurround: "Left Side Surround"
        case .rightSideSurround: "Right Side Surround"
        case .leftRearSurround: "Left Rear Surround"
        case .rightRearSurround: "Right Rear Surround"
        case .centerSurround: "Center Surround"
        case .leftCenter: "Left Center"
        case .rightCenter: "Right Center"
        case .leftWide: "Left Wide"
        case .rightWide: "Right Wide"
        case .lfe2: "LFE 2"
        case .topFrontLeft: "Top Front Left"
        case .topFrontCenter: "Top Front Center"
        case .topFrontRight: "Top Front Right"
        case .topSideLeft: "Top Side Left"
        case .topSideRight: "Top Side Right"
        case .topCenter: "Top Center"
        case .topRearLeft: "Top Rear Left"
        case .topRearCenter: "Top Rear Center"
        case .topRearRight: "Top Rear Right"
        case .bottomFrontLeft: "Bottom Front Left"
        case .bottomFrontCenter: "Bottom Front Center"
        case .bottomFrontRight: "Bottom Front Right"
        }
    }

    var shortTitle: String {
        switch self {
        case .mono: "M"
        case .left: "L"
        case .right: "R"
        case .center: "C"
        case .lfe: "LFE"
        case .leftSurround: "Ls"
        case .rightSurround: "Rs"
        case .leftSideSurround: "Lss"
        case .rightSideSurround: "Rss"
        case .leftRearSurround: "Lrs"
        case .rightRearSurround: "Rrs"
        case .centerSurround: "Cs"
        case .leftCenter: "Lc"
        case .rightCenter: "Rc"
        case .leftWide: "Lw"
        case .rightWide: "Rw"
        case .lfe2: "LFE2"
        case .topFrontLeft: "Ltf"
        case .topFrontCenter: "Ctf"
        case .topFrontRight: "Rtf"
        case .topSideLeft: "Lts"
        case .topSideRight: "Rts"
        case .topCenter: "Ts"
        case .topRearLeft: "Ltr"
        case .topRearCenter: "Ctr"
        case .topRearRight: "Rtr"
        case .bottomFrontLeft: "Lbf"
        case .bottomFrontCenter: "Cbf"
        case .bottomFrontRight: "Rbf"
        }
    }

    /// The order of film, for what is shown: L C R, the surrounds, the LFE, then the heights, each row from left to right.
    /// The channels of a file are in another one (see `ChannelFormat.speakers`). No format has both Ls and Lss.
    static let filmOrder: [Speaker] = [
        .mono, .left, .leftCenter, .center, .rightCenter, .right,
        .leftSurround, .leftSideSurround, .rightSideSurround, .leftRearSurround, .centerSurround, .rightRearSurround, .rightSurround,
        .leftWide, .rightWide, .lfe, .lfe2,
        .topFrontLeft, .topFrontCenter, .topFrontRight, .topSideLeft, .topCenter, .topSideRight, .topRearLeft, .topRearCenter, .topRearRight,
        .bottomFrontLeft, .bottomFrontCenter, .bottomFrontRight,
    ]

    var isLFE: Bool { self == .lfe || self == .lfe2 }

    /// In degrees: the azimuth to the left of the front, the elevation above the ears. nil for the LFE, which has no direction.
    var direction: (azimuth: Double, elevation: Double)? {
        switch self {
        case .mono, .center: (0, 0)
        case .left: (30, 0)
        case .right: (-30, 0)
        case .lfe, .lfe2: nil
        case .leftSurround: (110, 0)
        case .rightSurround: (-110, 0)
        case .leftSideSurround: (90, 0)
        case .rightSideSurround: (-90, 0)
        case .leftRearSurround: (150, 0)
        case .rightRearSurround: (-150, 0)
        case .centerSurround: (180, 0)
        case .leftCenter: (15, 0)
        case .rightCenter: (-15, 0)
        case .leftWide: (60, 0)
        case .rightWide: (-60, 0)
        case .topFrontLeft: (45, 45)
        case .topFrontCenter: (0, 45)
        case .topFrontRight: (-45, 45)
        case .topSideLeft: (90, 45)
        case .topSideRight: (-90, 45)
        case .topCenter: (0, 90)
        case .topRearLeft: (135, 45)
        case .topRearCenter: (180, 45)
        case .topRearRight: (-135, 45)
        case .bottomFrontLeft: (45, -30)
        case .bottomFrontCenter: (0, -30)
        case .bottomFrontRight: (-45, -30)
        }
    }

    /// Its bit in a WAV channel mask, 0 for those the mask has no bit for. The surrounds of 5.1 are the "back" ones, as Pro Tools writes them,
    /// and so are the rear surrounds of 7.1, whose side surrounds are the "side" ones.
    var waveBit: UInt32 {
        switch self {
        case .left: 0x1
        case .right: 0x2
        case .center, .mono: 0x4
        case .lfe: 0x8
        case .leftSurround, .leftRearSurround: 0x10
        case .rightSurround, .rightRearSurround: 0x20
        case .leftCenter: 0x40
        case .rightCenter: 0x80
        case .centerSurround: 0x100
        case .leftSideSurround: 0x200
        case .rightSideSurround: 0x400
        case .topCenter: 0x800
        case .topFrontLeft: 0x1000
        case .topFrontCenter: 0x2000
        case .topFrontRight: 0x4000
        case .topRearLeft: 0x8000
        case .topRearCenter: 0x1_0000
        case .topRearRight: 0x2_0000
        case .leftWide, .rightWide, .lfe2, .topSideLeft, .topSideRight, .bottomFrontLeft, .bottomFrontCenter, .bottomFrontRight: 0
        }
    }

    /// The same place when a format is recognized: the surrounds of 5.1 are the side surrounds of 7.1.
    var matchingKey: Speaker {
        switch self {
        case .leftSideSurround: .leftSurround
        case .rightSideSurround: .rightSurround
        default: self
        }
    }

    /// Where it goes in a format that doesn't have it: the first of these whose speakers are all there, with their level.
    /// Each ends with the left and right, which every format but mono has.
    var fallbacks: [[(Speaker, Float)]] {
        let half: Float = 0.7071, quarter: Float = 0.5
        return switch self {
        case .mono, .center: [[(.left, half), (.right, half)]]
        case .lfe, .lfe2: [[(.lfe, 1)], []]
        case .leftSurround: [[(.leftSideSurround, 1)], [(.leftRearSurround, 1)], [(.centerSurround, half)], [(.left, half)]]
        case .rightSurround: [[(.rightSideSurround, 1)], [(.rightRearSurround, 1)], [(.centerSurround, half)], [(.right, half)]]
        case .leftSideSurround: [[(.leftSurround, 1)], [(.leftRearSurround, 1)], [(.centerSurround, half)], [(.left, half)]]
        case .rightSideSurround: [[(.rightSurround, 1)], [(.rightRearSurround, 1)], [(.centerSurround, half)], [(.right, half)]]
        case .leftRearSurround: [[(.leftSurround, 1)], [(.leftSideSurround, 1)], [(.centerSurround, half)], [(.left, half)]]
        case .rightRearSurround: [[(.rightSurround, 1)], [(.rightSideSurround, 1)], [(.centerSurround, half)], [(.right, half)]]
        case .centerSurround: [[(.leftRearSurround, half), (.rightRearSurround, half)], [(.leftSurround, half), (.rightSurround, half)],
                               [(.leftSideSurround, half), (.rightSideSurround, half)], [(.left, half), (.right, half)]]
        case .leftCenter: [[(.left, half), (.center, half)], [(.left, 1)]]
        case .rightCenter: [[(.right, half), (.center, half)], [(.right, 1)]]
        case .leftWide: [[(.left, half), (.leftSideSurround, half)], [(.left, half), (.leftSurround, half)], [(.left, 1)]]
        case .rightWide: [[(.right, half), (.rightSideSurround, half)], [(.right, half), (.rightSurround, half)], [(.right, 1)]]
        case .topFrontLeft: [[(.topSideLeft, 1)], [(.topCenter, half)], [(.left, half)]]
        case .topFrontRight: [[(.topSideRight, 1)], [(.topCenter, half)], [(.right, half)]]
        case .topFrontCenter: [[(.topFrontLeft, half), (.topFrontRight, half)], [(.topSideLeft, half), (.topSideRight, half)], [(.topCenter, half)],
                               [(.center, half)], [(.left, quarter), (.right, quarter)]]
        case .topSideLeft: [[(.topFrontLeft, half), (.topRearLeft, half)], [(.topFrontLeft, 1)], [(.topCenter, half)], [(.leftSideSurround, half)],
                            [(.leftSurround, half)], [(.left, half)]]
        case .topSideRight: [[(.topFrontRight, half), (.topRearRight, half)], [(.topFrontRight, 1)], [(.topCenter, half)], [(.rightSideSurround, half)],
                             [(.rightSurround, half)], [(.right, half)]]
        case .topCenter: [[(.topSideLeft, half), (.topSideRight, half)], [(.topFrontLeft, quarter), (.topFrontRight, quarter), (.topRearLeft, quarter),
                          (.topRearRight, quarter)], [(.left, quarter), (.right, quarter)]]
        case .topRearLeft: [[(.topSideLeft, 1)], [(.topCenter, half)], [(.leftRearSurround, half)], [(.leftSurround, half)], [(.leftSideSurround, half)],
                            [(.left, half)]]
        case .topRearRight: [[(.topSideRight, 1)], [(.topCenter, half)], [(.rightRearSurround, half)], [(.rightSurround, half)], [(.rightSideSurround, half)],
                             [(.right, half)]]
        case .topRearCenter: [[(.topRearLeft, half), (.topRearRight, half)], [(.topSideLeft, half), (.topSideRight, half)], [(.topCenter, half)],
                              [(.centerSurround, half)], [(.leftSurround, quarter), (.rightSurround, quarter)],
                              [(.leftRearSurround, quarter), (.rightRearSurround, quarter)], [(.left, quarter), (.right, quarter)]]
        case .bottomFrontLeft: [[(.left, half)]]
        case .bottomFrontRight: [[(.right, half)]]
        case .bottomFrontCenter: [[(.center, half)], [(.left, quarter), (.right, quarter)]]
        case .left, .right: []
        }
    }
}
