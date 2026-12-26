import SwiftUI

/// The main window's meter: the sound at the playhead, and the output of the sampler while it's heard.
struct MainLevelMeter: View {
    let model: AppModel

    var body: some View {
        let sampler = model.sampler, isSamplerHeard = sampler.player.isSounding
        let channels = model.waveform?.channels.count ?? model.sourceChannels.map(model.settings.channelCount) ?? 0
        let layout = model.waveform?.shownLayout(isNamed: !model.shownChannelNames.isEmpty)
        LevelMeter(player: model.player,
                   // Without a sound, the sampler has its own two bars, for as long as it has something to play.
                   channels: channels == 0 && sampler.tracks.contains { $0.sample != nil } ? 2 : channels,
                   waveform: model.waveform, order: model.waveform?.shownOrder(isNamed: !model.shownChannelNames.isEmpty) ?? [],
                   gain: model.settings.linearGain, clipGain: model.settings.clipGain, image: model.settings.image,
                   isPlaying: model.player.isPlaying || isSamplerHeard, style: model.meterStyle,
                   // The solo is the sound's, not the sampler's.
                   solo: isSamplerHeard && !model.player.isPlaying ? [] : model.soloChannels,
                   addedLevels: { [output = sampler.player.renderer.mainWindowOutput] in output.takeMixPeaks() },
                   addedChannels: Self.sides(channels: channels, layout: layout))
    }

    /// The channels that show the left and right of the sampler: those of the sound's format, or else the first and the third, as in L C R.
    static func sides(channels: Int, layout: ChannelFormat?) -> [Int] {
        if let speakers = layout?.speakers, let left = speakers.firstIndex(of: .left), let right = speakers.firstIndex(of: .right) { return [left, right] }
        return channels > 2 ? [0, 2] : [0, 1]
    }
}
