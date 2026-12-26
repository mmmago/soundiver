import AVFoundation

extension AVAudioFormat {
    /// With the layout effects expect for the formats the app knows: L R C LFE Ls Rs and the like.
    static func effect(sampleRate: Double, channels: Int) -> AVAudioFormat {
        let tag: AudioChannelLayoutTag? = switch ChannelFormat.guess(channels: channels) {
        case .lrc: kAudioChannelLayoutTag_MPEG_3_0_A
        case .quad: kAudioChannelLayoutTag_Quadraphonic
        case .surround50: kAudioChannelLayoutTag_MPEG_5_0_A
        case .surround51: kAudioChannelLayoutTag_MPEG_5_1_A
        default: nil
        }
        guard let tag, let layout = AVAudioChannelLayout(layoutTag: tag) else { return .float(sampleRate: sampleRate, channels: channels) }
        return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: layout)
    }
}
