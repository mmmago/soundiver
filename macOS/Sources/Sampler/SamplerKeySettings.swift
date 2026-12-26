import SwiftUI

/// How the keys play, those of a MIDI keyboard, of the computer and of the small piano. The curve takes the room that is left.
struct SamplerKeySettings: View {
    @Bindable var sampler: SamplerModel
    @Environment(\.waveformHighlightColor) private var highlightColor

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text("VELOCITY").font(.caption).bold().foregroundStyle(.secondary)
                Spacer(minLength: 0)
                presets
            }
            VelocityCurveEditor(sampler: sampler)
                .frame(minHeight: 40, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: 4))
                .help("How hard a key is hit, from left to right, and what is played, from bottom to top. Drag its ends, or bend it between them. ⌥-click or double-click to reset.")
            HStack(spacing: 6) {
                SamplerKnob("Key Vel.", value: $sampler.keyVelocity, in: SamplerModel.velocities, step: 1, resetsTo: 127, rest: SamplerModel.velocities.lowerBound, text: "\(Int(sampler.keyVelocity))",
                            help: "How hard the computer's keys and the piano on screen are hit, before the curve.", isCompact: true)
                Spacer(minLength: 0)
                SamplerKnob("Transpose", value: $sampler.transposition, in: SamplerModel.transpositions, step: 1, text: transposition,
                            help: "In semitones, for every key: the piano shows the keys that are down, not what they play.", isCompact: true)
            }
            HStack(spacing: 6) {
                toggle("HOLD", isOn: $sampler.holdsNotes, help: "A key plays until it's pressed again. Space stops them all.")
                toggle("PEDAL", isOn: $sampler.usesPedal, help: "The sustain pedal of a MIDI keyboard holds the notes. Off, it's only a source of modulation.")
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 6))
    }

    private var transposition: String {
        sampler.transposition.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0))) + " st"
    }

    private var presets: some View {
        Menu {
            ForEach(VelocityCurve.Preset.allCases) { preset in
                Toggle(preset.rawValue, isOn: Binding { sampler.velocityCurve.preset == preset } set: { _ in sampler.velocityCurve = preset.curve })
            }
        } label: {
            SamplerPill {
                HStack(spacing: 4) {
                    Text(sampler.velocityCurve.preset?.rawValue ?? "Custom").font(.caption)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Soft: loud with a light touch. Hard: it takes a strong one. Fixed: every key at full level.")
        .accessibilityLabel("Velocity Curve")
        .accessibilityValue(sampler.velocityCurve.preset?.rawValue ?? "Custom")
    }

    private func toggle(_ title: String, isOn: Binding<Bool>, help: String) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            SamplerPill(fill: isOn.wrappedValue ? AnyShapeStyle(highlightColor?.color ?? .accentColor) : nil, isWide: true) {
                Text(title).font(.caption).foregroundStyle(isOn.wrappedValue ? AnyShapeStyle(.black) : AnyShapeStyle(.primary)).frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title.capitalized)
        .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}
