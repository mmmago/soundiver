import SwiftUI

/// What an LFO does along the sound.
struct SamplerLFOCurve: View {
    let sampler: SamplerModel
    let index: Int

    var body: some View { Steady { SamplerLFODrawing(viewport: sampler.viewport, content: content) } }

    private var content: SamplerLFONSView.Content {
        let track = sampler.track
        // With only one control, its own values.
        var ends = ["100%", "0%"]
        if var row = sampler.onlyModulation(of: .lfo(index)), let target = row.target {
            // The line is drawn within the range.
            row.range = .init()
            switch target {
            case .parameter(let parameter, _), .lfo(_, let parameter, _): ends = [1, 0].map { parameter.text(at: sampler.position($0, row), on: track) }
            case .source(let parameter, _): ends = [1, 0].map { parameter.text(at: sampler.position($0, row)) }
            case .plugin: break
            }
        }
        // In grains, the key and the tuning don't count.
        let speed = track.grain.isOn ? (track.grain.speed > 0 ? track.grain.speed : 1) : exp2(track.tuning.total / 12)
        return .init(index: index, sample: track.sample, region: track.region, wave: sampler.lfo(index).wave(index, ofTrack: track.id), framesPerSecond: (track.sample?.sampleRate ?? 48000) * speed,
                     top: ends[0], bottom: ends[1], color: SamplerLFO.color(index))
    }
}

/// SwiftUI's side of `SamplerLFONSView`.
private struct SamplerLFODrawing: NSViewRepresentable {
    let viewport: SamplerViewport
    let content: SamplerLFONSView.Content

    func makeNSView(context: Context) -> SamplerLFONSView { SamplerLFONSView(viewport: viewport) }
    func updateNSView(_ view: SamplerLFONSView, context: Context) { view.update(content) }
}
