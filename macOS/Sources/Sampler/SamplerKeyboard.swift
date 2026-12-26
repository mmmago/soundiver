import SwiftUI

/// A small piano and what plays the sampler. Or, in their place, only the modulations of the track ("MOD", then "KEY" to come back), unless they're a module
/// of their own.
struct SamplerKeyboard: View {
    @Bindable var sampler: SamplerModel
    @Environment(\.waveformHighlightColor) private var highlightColor

    var body: some View {
        let state = sampler.moduleState
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                if !sampler.layout.arrangement.tile.modules.contains(.modulations) { modulationSwitch }
                if state.showsModulations { SamplerAddModulationButton(sampler: sampler) } else { octave }
                Spacer(minLength: 0)
                if !state.showsModulations { playedTracks }
            }
            if state.showsModulations {
                SamplerModulationList(sampler: sampler)
            } else {
                PianoKeyboard(sampler: sampler, pressed: sampler.pressedNotes.union(sampler.hostNotes), first: sampler.baseNote, color: highlightColor?.nsColor ?? .controlAccentColor)
                    // Higher, it would be all black keys.
                    .frame(minHeight: 60, maxHeight: 240)
                    .clipShape(.rect(cornerRadius: 4))
                HStack(spacing: 4) {
                    // In a DAW, its track plays.
                    if sampler.player.host == nil { MIDIInputPicker(midi: sampler.midi) }
                    if sampler.isPlugin { computerKeys }
                }
            }
        }
    }

    /// It says where it goes. With a dot while something is modulated.
    private var modulationSwitch: some View {
        let isShown = sampler.isModulationShown, isUsed = sampler.track.modulations.contains { $0.isOn && $0.source != nil && $0.target != nil }
        return Button { sampler.isModulationShown.toggle() } label: {
            SamplerPill {
                // As wide with the one or the other, and with the dot: nothing moves beside it.
                Text(isShown ? "KEY" : "MOD")
                    .frame(width: 32)
                    .overlay(alignment: .trailing) { if isUsed, !isShown { Circle().fill(.tint).frame(width: 4, height: 4).offset(x: 4) } }
            }
        }
        .buttonStyle(.plain)
        .help(isShown ? "Back to the piano. The computer's keyboard plays all the same." : "The modulations of the track, in place of the piano: what moves its controls, how much and how far")
        .accessibilityLabel(isShown ? "Piano" : "Modulations")
    }

    /// Of the piano, and of the computer's keys.
    private var octave: some View {
        SamplerPill {
            HStack(spacing: 2) {
                octaveButton("minus", by: -1, "Octave Down")
                Text(PianoLayout.name(of: sampler.baseNote)).font(.caption).monospacedDigit().frame(width: 18)
                octaveButton("plus", by: 1, "Octave Up")
            }
            .padding(.horizontal, -4)
        }
    }

    private func octaveButton(_ symbol: String, by step: Int, _ title: String) -> some View {
        let key = ComputerKeys.octaveSteps.first { $0.value == step }.flatMap { ComputerKeys.label(of: $0.key) }
        return Button { sampler.shiftOctave(by: step) } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 16, height: 18)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title + (key.map { " (\($0))" } ?? ""))
        .accessibilityLabel(title)
    }

    private var computerKeys: some View {
        let isOn = sampler.usesComputerKeys, isAlone = sampler.player.host != nil
        return Button { sampler.usesComputerKeys.toggle() } label: {
            SamplerPill(fill: isOn ? AnyShapeStyle(.tint) : nil, isWide: isAlone) {
                HStack(spacing: 4) {
                    Image(systemName: "keyboard").font(.system(size: 10))
                    if isAlone { Text("Computer Keys").font(.caption) }
                }
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(maxWidth: isAlone ? .infinity : nil)
            }
        }
        .buttonStyle(.plain)
        .help(isOn ? "The computer's keyboard plays notes while this window has it: the DAW doesn't get those keys" : "Play with the computer's keyboard. Until then, its keys are the DAW's")
        .accessibilityLabel("Computer Keys")
        .accessibilityValue(isOn ? "On" : "Off")
    }

    private var playedTracks: some View {
        Menu {
            Picker("Keys Play", selection: $sampler.playsAllTracks) {
                Text("All Tracks").tag(true)
                Text("Selected Track").tag(false)
            }
            .pickerStyle(.inline)
        } label: {
            SamplerPill {
                HStack(spacing: 4) {
                    Text(sampler.playsAllTracks ? "All Tracks" : "Selected").font(.caption)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("What the keys play: every track at once, layered, with mute and solo to choose among them, or only the selected one")
        .accessibilityLabel("Keys play")
        .accessibilityValue(sampler.playsAllTracks ? "All Tracks" : "Selected Track")
    }
}
