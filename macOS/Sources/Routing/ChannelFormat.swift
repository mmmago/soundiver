/// What the channels of a sound are: speakers in the order of the channels in the file (SMPTE order: L R C LFE, then the surrounds, then
/// the heights), or Ambisonics (AmbiX: ACN order, SN3D).
enum ChannelFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case mono, stereo
    case lcr, lrc, lcrs, lrcs, surround40, quad, surround50, surround51, surround61, surround70, surround71, sdds71, surround90, surround91, cine91
    case surround502, surround504, surround512, surround514, surround702, surround704, surround706, surround712, surround714, surround716
    case surround904, surround906, surround908, surround912, surround914, surround916, surround918, surround1118
    case auro111, auro131, sony360, imax120, nhk222
    case ambisonics1, ambisonics2, ambisonics3, ambisonics4, ambisonics5, ambisonics6

    var id: Self { self }

    /// As they are shown in the menus, with a divider between them.
    static let sections: [[ChannelFormat]] = [
        [.mono, .stereo],
        [.lcr, .lrc, .lcrs, .lrcs, .surround40, .quad, .surround50, .surround51, .surround61, .surround70, .surround71, .sdds71, .surround90,
         .surround91, .cine91],
        [.surround502, .surround504, .surround512, .surround514, .surround702, .surround704, .surround706, .surround712, .surround714, .surround716,
         .surround904, .surround906, .surround908, .surround912, .surround914, .surround916, .surround918, .surround1118],
        [.auro111, .auro131, .sony360, .imax120, .nhk222],
        [.ambisonics1, .ambisonics2, .ambisonics3, .ambisonics4, .ambisonics5, .ambisonics6],
    ]

    var title: String {
        switch self {
        case .mono: "Mono"
        case .stereo: "Stereo"
        case .lcr: "LCR"
        case .lrc: "LRC"
        case .lcrs: "LCRS"
        case .lrcs: "LRCS"
        case .surround40: "4.0"
        case .quad: "Quad"
        case .surround50: "5.0"
        case .surround51: "5.1"
        case .surround61: "6.1"
        case .surround70: "7.0"
        case .surround71: "7.1"
        case .sdds71: "7.1 (SDDS)"
        case .surround90: "9.0"
        case .surround91: "9.1"
        case .cine91: "9.1 (Cine)"
        case .surround502: "5.0.2"
        case .surround504: "5.0.4"
        case .surround512: "5.1.2"
        case .surround514: "5.1.4"
        case .surround702: "7.0.2"
        case .surround704: "7.0.4"
        case .surround706: "7.0.6"
        case .surround712: "7.1.2"
        case .surround714: "7.1.4"
        case .surround716: "7.1.6"
        case .surround904: "9.0.4"
        case .surround906: "9.0.6"
        case .surround908: "9.0.8"
        case .surround912: "9.1.2"
        case .surround914: "9.1.4"
        case .surround916: "9.1.6"
        case .surround918: "9.1.8"
        case .surround1118: "11.1.8"
        case .auro111: "Auro 11.1"
        case .auro131: "Auro 13.1"
        case .sony360: "Sony 360 (5.5.3)"
        case .imax120: "IMAX 12.0"
        case .nhk222: "NHK 22.2"
        case .ambisonics1, .ambisonics2, .ambisonics3, .ambisonics4, .ambisonics5, .ambisonics6: "Ambisonics (\(ambisonicOrder ?? 0)OA)"
        }
    }

    var ambisonicOrder: Int? {
        switch self {
        case .ambisonics1: 1
        case .ambisonics2: 2
        case .ambisonics3: 3
        case .ambisonics4: 4
        case .ambisonics5: 5
        case .ambisonics6: 6
        default: nil
        }
    }

    static func ambisonics(order: Int) -> ChannelFormat? { allCases.first { $0.ambisonicOrder == order } }

    var channelCount: Int { ambisonicOrder.map { ($0 + 1) * ($0 + 1) } ?? speakers.count }

    /// In the order of the channels in the file. Empty for Ambisonics, whose channels aren't speakers.
    var speakers: [Speaker] {
        let front: [Speaker] = [.left, .right, .center]
        let lfe: [Speaker] = [.lfe]
        let surrounds: [Speaker] = [.leftSurround, .rightSurround]
        let sevenSurrounds: [Speaker] = [.leftSideSurround, .rightSideSurround, .leftRearSurround, .rightRearSurround]
        let wides: [Speaker] = [.leftWide, .rightWide]
        let tops2: [Speaker] = [.topSideLeft, .topSideRight]
        let tops4: [Speaker] = [.topFrontLeft, .topFrontRight, .topRearLeft, .topRearRight]
        let tops6: [Speaker] = [.topFrontLeft, .topFrontRight, .topSideLeft, .topSideRight, .topRearLeft, .topRearRight]
        let tops8 = tops6 + [.topFrontCenter, .topRearCenter]
        return switch self {
        case .mono: [.mono]
        case .stereo: [.left, .right]
        case .lcr: [.left, .center, .right]
        case .lrc: front
        case .lcrs: [.left, .center, .right, .centerSurround]
        case .lrcs, .surround40: front + [.centerSurround]
        case .quad: [.left, .right] + surrounds
        case .surround50: front + surrounds
        case .surround51: front + lfe + surrounds
        case .surround61: front + lfe + surrounds + [.centerSurround]
        case .surround70: front + sevenSurrounds
        case .surround71: front + lfe + sevenSurrounds
        case .sdds71: front + lfe + surrounds + [.leftCenter, .rightCenter]
        case .surround90: front + sevenSurrounds + wides
        case .surround91: front + lfe + sevenSurrounds + wides
        case .cine91: front + lfe + sevenSurrounds + [.leftCenter, .rightCenter]
        case .surround502: front + surrounds + tops2
        case .surround504: front + surrounds + tops4
        case .surround512: front + lfe + surrounds + tops2
        case .surround514: front + lfe + surrounds + tops4
        case .surround702: front + sevenSurrounds + tops2
        case .surround704: front + sevenSurrounds + tops4
        case .surround706: front + sevenSurrounds + tops6
        case .surround712: front + lfe + sevenSurrounds + tops2
        case .surround714: front + lfe + sevenSurrounds + tops4
        case .surround716: front + lfe + sevenSurrounds + tops6
        case .surround904: front + sevenSurrounds + wides + tops4
        case .surround906: front + sevenSurrounds + wides + tops6
        case .surround908: front + sevenSurrounds + wides + tops8
        case .surround912: front + lfe + sevenSurrounds + wides + tops2
        case .surround914: front + lfe + sevenSurrounds + wides + tops4
        case .surround916: front + lfe + sevenSurrounds + wides + tops6
        case .surround918: front + lfe + sevenSurrounds + wides + tops8
        case .surround1118: front + lfe + sevenSurrounds + wides + [.leftCenter, .rightCenter] + tops8
        // Auro's order: the heights (HL HR HC), the top (T), then the height surrounds (HLs HRs).
        case .auro111: front + lfe + surrounds + [.topFrontLeft, .topFrontRight, .topFrontCenter, .topCenter, .topRearLeft, .topRearRight]
        case .auro131: front + lfe + sevenSurrounds + [.topFrontLeft, .topFrontRight, .topFrontCenter, .topCenter, .topRearLeft, .topRearRight]
        // Five at ear level, five above, three below.
        case .sony360: front + surrounds + [.topFrontLeft, .topFrontRight, .topFrontCenter, .topRearLeft, .topRearRight,
                                            .bottomFrontLeft, .bottomFrontRight, .bottomFrontCenter]
        case .imax120: front + sevenSurrounds + [.topFrontLeft, .topFrontRight, .topRearLeft, .topRearRight, .topFrontCenter]
        // SMPTE ST 2036-2: FL FR FC LFE1 BL BR FLc FRc BC LFE2 SiL SiR TpFL TpFR TpFC TpC TpBL TpBR TpSiL TpSiR TpBC BtFC BtFL BtFR.
        case .nhk222: front + lfe + [.leftRearSurround, .rightRearSurround, .leftCenter, .rightCenter, .centerSurround, .lfe2,
                                     .leftSideSurround, .rightSideSurround, .topFrontLeft, .topFrontRight, .topFrontCenter, .topCenter,
                                     .topRearLeft, .topRearRight, .topSideLeft, .topSideRight, .topRearCenter,
                                     .bottomFrontCenter, .bottomFrontLeft, .bottomFrontRight]
        case .ambisonics1, .ambisonics2, .ambisonics3, .ambisonics4, .ambisonics5, .ambisonics6: []
        }
    }

    /// The channels from the first shown to the last, in the order of film (5.1: L C R Ls Rs LFE). Ambisonics stay in theirs.
    var filmOrder: [Int] {
        ambisonicOrder == nil ? Speaker.filmOrder.compactMap { speakers.firstIndex(of: $0) } : Array(0..<channelCount)
    }

    /// What a channel is called in the settings: its speaker, or its Ambisonics component.
    func title(ofChannel channel: Int) -> String {
        if ambisonicOrder != nil { return channel < 4 ? "\(Self.firstOrder[channel]) (ACN \(channel))" : "ACN \(channel)" }
        return speakers.indices.contains(channel) ? speakers[channel].title : "Channel \(channel + 1)"
    }

    /// What its badge says on the waveform.
    func shortTitle(ofChannel channel: Int) -> String {
        if ambisonicOrder != nil { return channel < 4 ? Self.firstOrder[channel] : "A\(channel)" }
        return speakers.indices.contains(channel) ? speakers[channel].shortTitle : String(channel + 1)
    }

    private static let firstOrder = ["W", "Y", "Z", "X"]

    /// WAV channel mask: which speakers the file has. Only those with a bit in it.
    var waveMask: UInt32 { speakers.reduce(0) { $0 | $1.waveBit } }

    /// The usual format for a number of channels, when nothing else says what they are. nil when there are too many possibilities,
    /// such as the tracks of a recorder: then they are all heard in the middle.
    static func guess(channels: Int) -> ChannelFormat? {
        switch channels {
        case 1: .mono
        case 2: .stereo
        case 3: .lrc
        case 4: .quad
        case 5: .surround50
        case 6: .surround51
        case 8: .surround71
        default: nil
        }
    }
}
