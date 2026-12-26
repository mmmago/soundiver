import SwiftUI

/// SwiftUI's side of `LevelMeterNSView`, for the sound of the main window.
struct LevelMeter: NSViewRepresentable {
    let player: PreviewPlayer
    let channels: Int
    let waveform: WaveformData?
    /// The channels from left to right, as on the waveform from top to bottom.
    let order: [Int]
    let gain: Float
    let clipGain: ClipGain
    let image: StereoImage
    let isPlaying: Bool
    let style: MeterStyle
    let solo: Set<Int>
    let addedLevels: () -> [Float]
    let addedChannels: [Int]

    func makeCoordinator() -> SoundLevels { SoundLevels(player: player) }

    func makeNSView(context: Context) -> LevelMeterNSView {
        let view = LevelMeterNSView()
        view.levels = { [sound = context.coordinator] in sound.take() }
        return view
    }

    func updateNSView(_ view: LevelMeterNSView, context: Context) {
        let sound = context.coordinator
        (sound.channels, sound.waveform, sound.gain, sound.clipGain, sound.image) = (channels, waveform, gain, clipGain, image)
        (sound.added, sound.addedChannels) = (addedLevels, addedChannels)
        view.update(channels: channels, order: order, isPlaying: isPlaying, style: style, solo: solo)
    }
}
