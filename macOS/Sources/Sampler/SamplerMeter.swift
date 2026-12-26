import SwiftUI

/// The main window's level meter, for a track of the sampler or its master: its channels side by side, or one over the other when it lies along a horizontal fader.
struct SamplerMeter: NSViewRepresentable {
    let player: SamplerPlayer
    let style: MeterStyle
    var axis = Axis.vertical
    var channels = 2
    /// The channels from the first shown, in the order of film. Empty: as they are.
    var order: [Int] = []
    /// The loudest samples of each since the last time.
    let levels: () -> [Float]

    func makeNSView(context: Context) -> LevelMeterNSView { LevelMeterNSView(isHorizontal: axis == .horizontal) }

    func updateNSView(_ view: LevelMeterNSView, context: Context) {
        view.levels = levels
        view.update(channels: channels, order: order, isPlaying: player.isSounding, style: style, solo: [])
    }
}
