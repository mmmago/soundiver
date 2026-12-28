/// What the meter of the main window shows: the sound at the playhead, with the gain but without the listening volume (what Pro Tools will receive), and what is heard
/// along with it (the sampler).
@MainActor
final class SoundLevels {
    private let player: PreviewPlayer
    var channels = 0
    var waveform: WaveformData?
    var gain: Float = 1
    /// The width, and the pan's level of each channel.
    var image = StereoImage()
    /// The left and right of the sampler since the last time, shown on `addedChannels`.
    var added: () -> [Float] = { [] }
    var addedChannels = [0, 1]
    private var lastFrame: Int?

    init(player: PreviewPlayer) { self.player = player }

    /// The loudest sample of each channel since the last time.
    func take() -> [Float] {
        let peaks = soundPeaks(), added = added()
        guard let loudest = added.max(), loudest > 0 else { return peaks }
        // A mono sound has one bar for both.
        if channels == 1 { return [max(peaks.first ?? 0, loudest)] }
        return (0..<channels).map { channel in
            let side = addedChannels.firstIndex(of: channel)
            return max(peaks.indices.contains(channel) ? peaks[channel] : 0, side.flatMap { added.indices.contains($0) ? added[$0] : nil } ?? 0)
        }
    }

    /// Those of the sound at the playhead.
    private func soundPeaks() -> [Float] {
        guard let waveform, let frame = player.position else {
            lastFrame = nil
            return []
        }
        // Not from one portion to the next: what's between them isn't played.
        let longest = Int(waveform.sampleRate / 4)
        let last = lastFrame.flatMap { ($0 <= frame || player.isShuttling) && abs(frame - $0) < longest ? $0 : nil } ?? frame
        lastFrame = frame
        // Backward when it's wound back like a tape.
        let heard = min(last, frame)...max(last, frame)
        // The player's: it has the line while it's being drawn.
        let gain = gain * player.settings.clipGain.peak(in: Range(heard))
        let sides = image.pan.levels(channels: waveform.channels.count)
        return waveform.channels.indices.map { channel in
            let bins = waveform.bins(of: channel, width: image.width)
            let first = heard.lowerBound / waveform.framesPerBin, last = min(heard.upperBound / waveform.framesPerBin, bins.count - 1)
            guard first <= last else { return 0 }
            return (first...last).reduce(0) { max($0, -bins[$1].low, bins[$1].high) } * gain * sides[channel]
        }
    }
}
