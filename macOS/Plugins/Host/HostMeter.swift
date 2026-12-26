import SwiftUI

/// What the track gets from the app, a bar of lamps for each of its channels, in the order of film as in the app.
struct HostMeter: NSViewRepresentable {
    let speakers: [Speaker]
    let isReceiving: Bool
    let levels: () -> [Float]

    func makeNSView(context: Context) -> LevelMeterNSView { LevelMeterNSView() }

    func updateNSView(_ view: LevelMeterNSView, context: Context) {
        func place(_ channel: Int) -> Int { Speaker.filmOrder.firstIndex(of: speakers[channel]) ?? .max }
        view.levels = levels
        view.labels = speakers.map(\.shortTitle)
        view.update(channels: speakers.count, order: speakers.indices.sorted { (place($0), $0) < (place($1), $1) }, isPlaying: isReceiving, style: .analog, solo: [])
    }
}
