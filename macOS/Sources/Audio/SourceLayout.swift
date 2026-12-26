import AVFoundation

/// What the channels of a file are, when it says so: its WAV channel mask or its channel layout, or "AmbiX" and the like in its name.
enum SourceLayout {
    /// nil when nothing says it: the channels are then judged by their number (`ChannelFormat.guess`).
    static func detect(_ url: URL, name: String) -> ChannelFormat? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let channels = Int(file.fileFormat.channelCount)
        if let order = AmbisonicsName.order(in: name, channels: channels) { return .ambisonics(order: order) }
        guard channels > 2, let layout = file.fileFormat.channelLayout else { return nil }
        return format(of: layout.layout, channels: channels)
    }

    static func format(of layout: UnsafePointer<AudioChannelLayout>, channels: Int) -> ChannelFormat? {
        let candidates = ChannelFormat.allCases.filter { $0.channelCount == channels && $0.ambisonicOrder == nil }
        if layout.pointee.mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelBitmap {
            let mask = layout.pointee.mChannelBitmap.rawValue
            let matching = candidates.filter { $0.waveMask == mask }
            // A WAV's channels are in the order of the bits of its mask, but 7.1 is written side surrounds first.
            return matching.first { $0.speakers.map(\.waveBit) == $0.speakers.map(\.waveBit).sorted() } ?? matching.first
        }
        let found = Self.speakers(of: layout)
        guard found.count == channels, !found.contains(nil) else { return nil }
        let speakers = found.compactMap { $0 }, keys = speakers.map(\.matchingKey)
        let matching = candidates.filter { Set($0.speakers.map(\.matchingKey)) == Set(keys) }
        if let format = matching.first(where: { $0.speakers.map(\.matchingKey) == keys }) ?? matching.first { return format }
        // macOS reads the "back" speakers of a WAV mask as rear surrounds, also in 5.1: the speakers of the mask then.
        guard speakers.allSatisfy({ $0.waveBit != 0 }) else { return nil }
        let mask = speakers.reduce(0) { $0 | $1.waveBit }
        return candidates.first { $0.waveMask == mask }
    }

    /// The speaker of each channel of `layout`, nil for those that aren't speakers the app knows (or not a speaker at all).
    static func speakers(of layout: UnsafePointer<AudioChannelLayout>) -> [Speaker?] {
        let tag = layout.pointee.mChannelLayoutTag
        let count = Int(layout.pointee.mNumberChannelDescriptions)
        if count > 0 {
            // The descriptions follow the layout in memory, past the one its type has room for.
            let offset = MemoryLayout<AudioChannelLayout>.offset(of: \AudioChannelLayout.mChannelDescriptions) ?? 12
            let first = (UnsafeRawPointer(layout) + offset).assumingMemoryBound(to: AudioChannelDescription.self)
            return UnsafeBufferPointer(start: first, count: count).map { speaker(for: $0.mChannelLabel) }
        }
        // A tag or a bitmap: expanded to descriptions.
        var size: UInt32 = 0
        let specifier: AudioFormatPropertyID = tag == kAudioChannelLayoutTag_UseChannelBitmap
            ? kAudioFormatProperty_ChannelLayoutForBitmap : kAudioFormatProperty_ChannelLayoutForTag
        var value: UInt32 = tag == kAudioChannelLayoutTag_UseChannelBitmap ? layout.pointee.mChannelBitmap.rawValue : tag
        guard AudioFormatGetPropertyInfo(specifier, 4, &value, &size) == noErr, size > 0 else { return [] }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioChannelLayout>.alignment)
        defer { memory.deallocate() }
        guard AudioFormatGetProperty(specifier, 4, &value, &size, memory) == noErr else { return [] }
        // The tag stays, with the descriptions filled in.
        let expanded = memory.assumingMemoryBound(to: AudioChannelLayout.self)
        guard expanded.pointee.mNumberChannelDescriptions > 0 else { return [] }
        return speakers(of: expanded)
    }

    private static func speaker(for label: AudioChannelLabel) -> Speaker? {
        switch label {
        case kAudioChannelLabel_Mono: .mono
        case kAudioChannelLabel_Left: .left
        case kAudioChannelLabel_Right: .right
        case kAudioChannelLabel_Center: .center
        case kAudioChannelLabel_LFEScreen: .lfe
        case kAudioChannelLabel_LFE2: .lfe2
        case kAudioChannelLabel_LeftSurround: .leftSurround
        case kAudioChannelLabel_RightSurround: .rightSurround
        case kAudioChannelLabel_LeftSurroundDirect: .leftSideSurround
        case kAudioChannelLabel_RightSurroundDirect: .rightSideSurround
        case kAudioChannelLabel_RearSurroundLeft: .leftRearSurround
        case kAudioChannelLabel_RearSurroundRight: .rightRearSurround
        case kAudioChannelLabel_CenterSurround: .centerSurround
        case kAudioChannelLabel_LeftCenter: .leftCenter
        case kAudioChannelLabel_RightCenter: .rightCenter
        case kAudioChannelLabel_LeftWide: .leftWide
        case kAudioChannelLabel_RightWide: .rightWide
        case kAudioChannelLabel_VerticalHeightLeft: .topFrontLeft
        case kAudioChannelLabel_VerticalHeightCenter: .topFrontCenter
        case kAudioChannelLabel_VerticalHeightRight: .topFrontRight
        case kAudioChannelLabel_LeftTopMiddle: .topSideLeft
        case kAudioChannelLabel_RightTopMiddle: .topSideRight
        case kAudioChannelLabel_TopCenterSurround: .topCenter
        case kAudioChannelLabel_TopBackLeft, kAudioChannelLabel_LeftTopRear: .topRearLeft
        case kAudioChannelLabel_TopBackCenter, kAudioChannelLabel_CenterTopRear: .topRearCenter
        case kAudioChannelLabel_TopBackRight, kAudioChannelLabel_RightTopRear: .topRearRight
        case kAudioChannelLabel_LeftBottom: .bottomFrontLeft
        case kAudioChannelLabel_CenterBottom: .bottomFrontCenter
        case kAudioChannelLabel_RightBottom: .bottomFrontRight
        default: nil
        }
    }
}
