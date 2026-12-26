import SwiftUI

/// The knob of the rate of an LFO. In its right-click menu, one cycle for the whole sound instead.
struct SamplerLFORate: View {
    let sampler: SamplerModel
    let index: Int

    var body: some View {
        let rate = sampler.lfoRate(index), track = sampler.track, fitting = SamplerLFO.fittingRate(track.region, sampleRate: track.sample?.sampleRate ?? 48000), first = SamplerLFO.position(ofRate: SamplerLFO.firstRate)
        return SamplerKnob("Rate", value: Binding { rate.map(SamplerLFO.position) ?? SamplerLFO.position(ofRate: fitting) } set: { position in
            sampler.edit(sampler.selection) { $0.lfos[index].rate = position == first ? SamplerLFO.firstRate : SamplerLFO.rate(atPosition: position) }
        }, in: 0...1, step: 0, resetsTo: first, rest: 0, text: SamplerLFO.text(ofRate: rate ?? fitting),
                           help: "How many cycles in a second. Right-click for one from the start to the end of the sound, whatever its length.", isCompact: true, valueWidth: 54)
            .contextMenu {
                Toggle("One Cycle from Start to End", isOn: Binding { sampler.lfoRate(index) == nil } set: { isOn in
                    sampler.edit(sampler.selection) { $0.lfos[index].rate = isOn ? nil : fitting.clamped(SamplerLFO.rates.lowerBound, SamplerLFO.rates.upperBound) }
                })
            }
    }
}
