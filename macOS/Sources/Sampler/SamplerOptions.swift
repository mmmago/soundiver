import SwiftUI

/// At first right under the waveform: how many notes the track plays at once, whether it's in grains, its loop, whether it plays the regions of its sound, and at the right
/// what starts its notes and their envelope (ADSR).
/// In a narrow place, the envelope is under the rest.
struct SamplerOptions: View {
    let sampler: SamplerModel
    let isNarrow: Bool
    @Environment(\.waveformHighlightColor) private var highlightColor

    var body: some View {
        let track = sampler.track, arrangement = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        arrangement {
            playback(track).frame(maxWidth: .infinity, alignment: .leading).frame(height: 28)
            SamplerADSR(sampler: sampler).frame(height: 28)
        }
        .disabled(track.sample == nil)
        .opacity(track.sample == nil ? 0.4 : 1)
    }

    private func playback(_ track: SamplerTrack) -> some View {
        let region = track.region
        return HStack(spacing: 8) {
            voices(track.voices).wireable(.voices, showsBar: true, in: sampler)
            toggle("GRAIN", .grain, isOn: track.grain.isOn, color: .systemGreen, help: "Play the sound in grains: short pieces of it, over one another, taken around the playhead") { $0.grain.isOn.toggle() }
            regions(track)
            toggle("LOOP", .loop, isOn: region.isLooping, color: .systemOrange,
                   help: "Repeat the part between the start and the end of the loop for as long as the note is held, and while it's released") { $0.region.isLooping.toggle() }
            HStack(spacing: 8) {
                // Over the whole sound: they stop at S, at E and at each other.
                knob("Loop Start", value: Binding { Double(region.loopStart) } set: { frame in edit { $0.moveLoopStart(to: Int(frame)) } },
                     in: 0...Double(max(1, region.frames)), resetsTo: Double(region.start), text: time(region.loopStart), width: 56, help: "Where the loop goes back to.")
                    .wireable(.loopStart, in: sampler)
                knob("Loop Stop", value: Binding { Double(region.loopEnd) } set: { frame in edit { $0.moveLoopEnd(to: Int(frame)) } },
                     in: 0...Double(max(1, region.frames)), resetsTo: Double(region.end), text: time(region.loopEnd), width: 56, help: "Where the loop goes back from.")
                    .wireable(.loopEnd, in: sampler)
                knob("XFade", value: Binding { SamplerEnvelope.position(ofSeconds: Double(region.crossfade) / rate) }
                     set: { position in edit { $0.setCrossfade(Int((SamplerEnvelope.seconds(atPosition: position) * rate).rounded())) } },
                     in: 0...1, step: 0, resetsTo: SamplerEnvelope.position(ofSeconds: 480 / rate), text: SamplerAmpBlock.duration(Double(region.crossfade) / rate),
                     help: "How long the end of the loop is mixed with its start: half of the loop at most.")
                    .wireable(.crossfade, in: sampler)
            }
            // Each region loops as a whole.
            .disabled(!region.isLooping || track.playedPortions != nil)
            .opacity(region.isLooping && track.playedPortions == nil || track.sample == nil ? 1 : 0.4)
        }
    }

    private func voices(_ count: Int) -> some View {
        Menu {
            Picker("Voices", selection: Binding { count } set: { sampler.track.voices = $0 }) {
                ForEach(SamplerTrack.voiceChoices, id: \.self) { Text("\($0)") }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            SamplerPill {
                HStack(spacing: 4) {
                    Text("Voices").foregroundStyle(.secondary)
                    // Nothing moves beside it from 1 to 128.
                    Text("\(count)").monospacedDigit().frame(minWidth: 22, alignment: .trailing)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("The most notes the track plays at once: one more takes the place of the oldest")
        .accessibilityLabel("Voices")
        .accessibilityValue("\(count)")
    }

    /// In the color of the regions on the waveform.
    private func regions(_ track: SamplerTrack) -> some View {
        Button { sampler.edit(sampler.selection) { $0.playsPortions.toggle() } } label: {
            SamplerPill(fill: track.playsPortions ? AnyShapeStyle(highlightColor?.color ?? .accentColor) : nil) {
                Text("REGION").foregroundStyle(track.playsPortions ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
            }
        }
        .buttonStyle(.plain)
        .help("Each note plays one of the regions selected on the waveform, by chance, and never the same one twice in a row. Drag on the waveform to select one more, ⌘-click one to remove it.")
        .accessibilityLabel("Region")
        .accessibilityValue(track.playsPortions ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    /// Filled while it's on.
    private func toggle(_ title: String, _ parameter: SamplerParameter, isOn: Bool, color: NSColor, help: String, change: @escaping (inout SamplerTrack) -> Void) -> some View {
        let target = SamplerTarget.parameter(parameter, strip: sampler.selection), isMoved = !sampler.sources(moving: target).isEmpty
        return Button { sampler.edit(sampler.selection, change) } label: {
            SamplerPill(fill: isOn && !isMoved ? AnyShapeStyle(Color(nsColor: color)) : nil) {
                Text(title).foregroundStyle(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
            }
            .background {
                if isMoved { SamplerMotionFill(source: .init(motion: sampler.motion, target: target), style: .lamp(on: color, off: .clear, isOn: isOn), cornerRadius: 10) }
            }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(parameter.title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .wireable(parameter, in: sampler)
    }

    private var rate: Double { sampler.track.sample?.sampleRate ?? 48000 }

    private func time(_ frame: Int) -> String { TimeText.string(Double(frame) / rate, decimals: 3) }

    private func edit(_ change: (inout SampleRegion) -> Void) { sampler.edit(sampler.selection) { change(&$0.region) } }

    private func knob(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 1, resetsTo resetValue: Double, text: String, width: CGFloat = 44,
                      help: String) -> some View {
        SamplerKnob(title, value: value, in: range, step: step, resetsTo: resetValue, rest: range.lowerBound, text: text, help: help, isCompact: true, valueWidth: width)
    }
}
