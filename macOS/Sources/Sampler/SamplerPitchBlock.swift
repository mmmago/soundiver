import SwiftUI

/// PITCH, its knobs on top of each other, or side by side when there's no height for it: how far the track is tuned from its sound's own pitch, heard on C3.
struct SamplerPitchBlock: View {
    let sampler: SamplerModel
    let isRow: Bool

    var body: some View {
        let tuning = sampler.track.tuning, arrangement = isRow ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        SamplerBlock(title: "PITCH") {
            arrangement {
                Spacer(minLength: 0)
                knob("Oct", .octave, \.octave, in: SamplerTuning.octaves, text: Self.signed(tuning.octave), help: "Octaves")
                Spacer(minLength: 4)
                knob("Semi", .semitones, \.semitones, in: SamplerTuning.semitoneRange, text: Self.signed(tuning.semitones), help: "Semitones")
                Spacer(minLength: 4)
                knob("Cents", .cents, \.cents, in: SamplerTuning.centRange, text: Self.signed(tuning.cents), help: "Hundredths of a semitone")
                Spacer(minLength: 0)
            }
        }
    }

    private func knob(_ title: String, _ parameter: SamplerParameter, _ path: WritableKeyPath<SamplerTuning, Double>, in range: ClosedRange<Double>, text: String, help: String) -> some View {
        SamplerKnob(title, value: Binding { sampler.track.tuning[keyPath: path] } set: { sampler.track.tuning[keyPath: path] = $0 },
                    in: range, step: 1, text: text, help: help + ". The sound plays faster or slower, like tape.")
            .wireable(parameter, in: sampler)
    }

    private static func signed(_ value: Double) -> String {
        value.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0)))
    }
}
