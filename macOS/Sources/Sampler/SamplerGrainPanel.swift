import SwiftUI

/// Right under the waveform while the track is in grains: how they are taken around the playhead.
struct SamplerGrainPanel: View {
    let sampler: SamplerModel
    /// In two rows.
    let isNarrow: Bool

    var body: some View {
        Group {
            if isNarrow {
                VStack(spacing: 12) {
                    HStack(spacing: 0) { playhead }
                    HStack(spacing: 0) { chance }
                }
            } else {
                HStack(spacing: 0) {
                    playhead
                    gap
                    chance
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: isNarrow ? 76 : 36)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 6))
        .disabled(sampler.track.sample == nil)
        // As “GRAIN” is.
        .environment(\.waveformHighlightColor, RGBColor(nsColor: .systemGreen))
    }

    private var rate: Double { sampler.track.sample?.sampleRate ?? 48000 }

    @ViewBuilder private var playhead: some View {
        let grain = sampler.track.grain, first = sampler.track.firstGrain, region = sampler.track.region
        knob("Start", .grainStart, \.start, in: 0...1, step: 0, resetsTo: first.start, rest: 0,
             text: sampler.track.playedPortions != nil ? percent(grain.start) : TimeText.string((Double(region.start) + grain.start * Double(region.length)) / rate, decimals: 3), width: 56,
             help: "Where the playhead starts, from S to E, or along each region. Turned while a note plays, it moves the playhead.")
        gap
        knob("Density", .grainDensity, \.density, at: SamplerGrain.position(ofDensity:), from: SamplerGrain.density(atPosition:), text: SamplerGrain.text(ofDensity: grain.density),
             help: "How many grains start each second.")
        gap
        knob("Length", .grainLength, \.length, at: SamplerGrain.position(ofLength:), from: SamplerGrain.length(atPosition:), text: SamplerAmpBlock.duration(grain.length),
             help: "How long each grain is.")
        gap
        knob("Smooth", .grainSmooth, \.smooth, in: 0...1, step: 0.01, resetsTo: first.smooth, rest: 0, text: percent(grain.smooth),
             help: "How softly each grain comes and goes: at 0%, it's cut at both ends.")
    }

    @ViewBuilder private var chance: some View {
        let grain = sampler.track.grain, first = sampler.track.firstGrain, longest = Double(max(1, sampler.track.region.length)) / rate
        knob("Detune", .grainDetune, \.detune, at: SamplerGrain.position(ofDetune:), from: SamplerGrain.detune(atPosition:), text: SamplerGrain.text(ofDetune: grain.detune),
             help: "How far from the pitch of the key each grain may be, by chance, in semitones.")
        gap
        knob("Spray", .grainSpray, \.spray, at: { SamplerGrain.position(ofSpray: $0, longest: longest) }, from: { SamplerGrain.spray(atPosition: $0, longest: longest) },
             text: SamplerGrain.text(ofSpray: grain.spray), width: 56,
             help: "How far from the playhead each grain may start, by chance. All the way up: anywhere from S to E.")
        gap
        knob("Speed", .grainSpeed, \.speed, at: SamplerGrain.position(ofSpeed:), from: SamplerGrain.speed(atPosition:), text: percent(grain.speed),
             help: "How fast the playhead goes along the sound, whatever the key. At 0%, it stays at Start for as long as the key is held.")
        gap
        knob("Spread", .grainSpread, \.spread, in: 0...1, step: 0.01, resetsTo: first.spread, rest: 0, text: percent(grain.spread),
             help: "How far to the left or the right each grain may be, by chance.")
    }

    private var gap: some View { Spacer(minLength: 4) }

    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }

    /// The knob turns evenly along the positions, not the values.
    private func knob(_ title: String, _ parameter: SamplerParameter, _ path: WritableKeyPath<SamplerGrain, Double>, at position: @escaping (Double) -> Double,
                      from value: @escaping (Double) -> Double, text: String, width: CGFloat = 44, help: String) -> some View {
        SamplerKnob(title, value: Binding { position(sampler.track.grain[keyPath: path]) } set: { sampler.track.grain[keyPath: path] = value($0) }, in: 0...1, step: 0,
                    resetsTo: position(sampler.track.firstGrain[keyPath: path]), rest: 0, text: text, help: help, isCompact: true, valueWidth: width)
            .wireable(parameter, in: sampler)
    }

    private func knob(_ title: String, _ parameter: SamplerParameter, _ path: WritableKeyPath<SamplerGrain, Double>, in range: ClosedRange<Double>, step: Double, resetsTo resetValue: Double,
                      rest: Double?, text: String, width: CGFloat = 44, help: String) -> some View {
        SamplerKnob(title, value: Binding { sampler.track.grain[keyPath: path] } set: { sampler.track.grain[keyPath: path] = $0 }, in: range, step: step, resetsTo: resetValue, rest: rest,
                    text: text, help: help, isCompact: true, valueWidth: width)
            .wireable(parameter, in: sampler)
    }
}
