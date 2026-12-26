import SwiftUI

/// SwiftUI's side of `SamplerLineNSView`: a line of the track selected, or one of its ENVs.
struct SamplerLineEditor: NSViewRepresentable {
    let sampler: SamplerModel
    let subject: SamplerLineSubject
    let color: NSColor

    func makeNSView(context: Context) -> SamplerLineNSView { SamplerLineNSView(sampler: sampler) }

    func updateNSView(_ view: SamplerLineNSView, context: Context) {
        let track = sampler.track
        var row: SamplerModulation?
        if case .env(let index) = subject { row = sampler.onlyModulation(of: .env(index)) }
        view.update(sample: track.sample, region: track.region, envelope: subject.envelope(of: track), subject: subject, color: color) { height in
            subject.text(ofHeight: height, on: track, moving: row?.target) { position in row.map { sampler.position(position, $0) } ?? position }
        }
    }
}
