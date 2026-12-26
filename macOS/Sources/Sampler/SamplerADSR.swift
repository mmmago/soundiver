import SwiftUI

/// The envelope of the track's notes, at the end of the options, and before it what starts them: the key that goes down, or up.
struct SamplerADSR: View {
    let sampler: SamplerModel

    var body: some View {
        HStack(spacing: 8) {
            trigger
            stage("Attack", \.attack, rest: 0, help: "How long a note takes to reach full level.").wireable(.attack, in: sampler)
            stage("Decay", \.decay, rest: 0.2, help: "How long it takes to fall from full level to the sustain.").wireable(.decay, in: sampler)
            SamplerKnob("Sustain", value: Binding { sampler.track.envelope.sustain } set: { sampler.track.envelope.sustain = $0 }, in: 0...1, step: 0.01, resetsTo: 1, rest: 0,
                        text: sampler.track.envelope.sustain.formatted(.percent.precision(.fractionLength(0))), help: "The level it keeps while the key is held.", isCompact: true, valueWidth: 44)
                .wireable(.sustain, in: sampler)
            stage("Release", \.release, rest: 0.05, help: "How long it takes to fall silent once the key is released.").wireable(.release, in: sampler)
        }
    }

    private var trigger: some View {
        let isOn = sampler.track.triggersOnRelease
        return Button { sampler.edit(sampler.selection) { $0.triggersOnRelease.toggle() } } label: {
            SamplerPill(fill: isOn ? AnyShapeStyle(Color(nsColor: .systemPink)) : nil) { Text("REL. TRIG.").foregroundStyle(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(.primary)) }
        }
        .buttonStyle(.plain)
        .help("Release trigger: a note starts when its key is released, not when it's pressed. It's then played once to its end, without looping.")
        .accessibilityLabel("Release Trigger")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    /// The knob turns evenly along the positions, not the seconds.
    private func stage(_ title: String, _ path: WritableKeyPath<SamplerEnvelope, Double>, rest: Double, help: String) -> some View {
        SamplerKnob(title, value: Binding { SamplerEnvelope.position(ofSeconds: sampler.track.envelope[keyPath: path]) }
                    set: { sampler.track.envelope[keyPath: path] = SamplerEnvelope.seconds(atPosition: $0) },
                    in: 0...1, step: 0, resetsTo: SamplerEnvelope.position(ofSeconds: rest), rest: 0, text: SamplerAmpBlock.duration(sampler.track.envelope[keyPath: path]),
                    help: help, isCompact: true, valueWidth: 44)
    }
}
