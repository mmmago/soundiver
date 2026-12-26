import SwiftUI

/// A track in the mixer, or the master: its name, fader, level, pan, mute and solo. A click anywhere else selects it, a drag moves it.
/// Its controls also change the tracks selected with it.
struct SamplerStrip: View {
    let sampler: SamplerModel
    let track: SamplerTrack
    let meterStyle: MeterStyle
    let drag: SamplerTrackDrag?
    /// It lies along a row, its fader horizontal, for a mixer at a side of the window.
    let isRow: Bool
    @Environment(\.waveformHighlightColor) private var highlightColor

    private var isSelected: Bool { sampler.selection == track.id }
    private var isAlsoSelected: Bool { sampler.alsoSelected.contains(track.id) }
    private var title: String { sampler.title(ofStrip: track.id) }
    private var handle: SamplerTrackHandle { SamplerTrackHandle(sampler: sampler, strip: track.id, drag: drag) }

    var body: some View {
        Group {
            if isRow { row } else { column }
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
        .background { RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(isSelected ? 0.9 : isAlsoSelected ? 0.7 : 0.4)).modifier(handle) }
        .overlay {
            // The one shown over the mixer stands out.
            if isSelected || isAlsoSelected { RoundedRectangle(cornerRadius: 6).strokeBorder((highlightColor?.color ?? .accentColor).opacity(isSelected ? 1 : 0.5), lineWidth: 1).allowsHitTesting(false) }
        }
        .contentShape(.rect)
        .contextMenu {
            if !track.isMaster {
                let strips = sampler.strips(with: track.id)
                Button(strips.count > 1 ? "Clear \(strips.count) Tracks" : "Clear Track") { _ = sampler.clear(strips) }
                    .disabled(strips.allSatisfy { sampler.tracks[$0].content == .empty })
            }
        }
    }

    private var column: some View {
        VStack(spacing: 6) {
            name.modifier(handle)
            HStack(spacing: 0) {
                fader(.vertical).frame(width: 48)
                meter(.vertical).frame(width: Self.meterWidth(channels: channels))
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 0) {
                level
                Spacer(minLength: 2)
                panned
            }
            .minimumScaleFactor(0.8)
            .modifier(handle)
            ResettableSlider("Pan, \(title)", value: pan, in: -1...1, step: 0.01, marks: 5) { StereoPan($0).text }
                .frame(height: 18)
                .help("Pan. ⌥-click to center it.")
                .wireable(.pan, strip: track.id, in: sampler)
                .padding(.bottom, 4)
            HStack(spacing: 6) { switches }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    /// Lying: the level along the fader, the pan as a knob, then mute over solo.
    private var row: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    name
                    level
                }
                .modifier(handle)
                fader(.horizontal).frame(height: 22).padding(.top, 2)
                // Its thumb never touches the meter.
                Spacer(minLength: 7).frame(maxHeight: 11)
                meter(.horizontal).frame(height: channels > 2 ? 22 : 10)
            }
            VStack(spacing: 4) {
                Steady(width: 36, height: 16, alignment: .center) { panned.fixedSize() }.modifier(handle)
                SamplerKnob("Pan, \(title)", value: pan, in: -1...1, step: 0.01, text: track.pan.text, help: "Pan.", isBare: true, bareSize: 28)
                    .wireable(.pan, strip: track.id, in: sampler)
            }
            VStack(spacing: 4) { switches }.frame(width: 24)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxHeight: .infinity)
    }

    private var channels: Int { sampler.channelCount(ofStrip: track.id) }
    /// The speakers of the master, or the channels of the sound.
    private var order: [Int] { track.isMaster ? sampler.surround.state.format.filmOrder : track.meterOrder }

    /// With its scale, a bar at least 5 points wide for each channel.
    private static func meterWidth(channels: Int) -> CGFloat { channels > 2 ? 21 + 6 * CGFloat(channels) : 40 }
    static func width(channels: Int) -> CGFloat { 48 + meterWidth(channels: channels) + 16 }

    // MARK: What it's made of

    private var name: some View {
        HStack(spacing: 4) {
            if let place = sampler.order.firstIndex(of: track.id) {
                Text("\(place + 1)").foregroundStyle(.secondary)
            } else {
                Text("Master").bold()
            }
            switch track.content {
            case .empty: if !track.isMaster { Text(track.waiting == nil ? "Empty" : "Empty, preset").foregroundStyle(.tertiary) }
            case .loading: ProgressView().controlSize(.mini)
            case .ready: Text(track.name)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(height: 16)
        .help(track.isMaster ? "Master: every track goes through it" : "\(title): \(track.name.isEmpty ? track.waiting == nil ? "empty" : "empty, the next sound gets the settings of the preset" : track.name). Drag it to move the track, ⇧-click or ⌘-click to select more than one.")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected || isAlsoSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { sampler.selection = track.id }
    }

    private var level: some View { Text(Self.text(track.volume)).monospacedDigit().lineLimit(1) }

    private var panned: some View { Text(track.pan.text).monospacedDigit().lineLimit(1).foregroundStyle(track.pan.isCentered ? .secondary : .primary) }

    private func fader(_ axis: Axis) -> some View {
        ResettableSlider("Volume, \(title)", value: volume, in: 0...1, step: 0.01, resetsTo: ListeningVolume.unity, neutral: ListeningVolume.unity,
                         marks: 6, axis: axis, format: Self.text)
            .wireable(.volume, strip: track.id, in: sampler)
    }

    private func meter(_ axis: Axis) -> some View {
        SamplerMeter(player: sampler.player, style: meterStyle, axis: axis, channels: channels, order: order) { [output = sampler.player.renderer.outputs[track.id], channels] in
            output.takeMixPeaks(channels: channels)
        }
    }

    @ViewBuilder private var switches: some View {
        switchButton("M", isOn: track.isMuted, color: .systemRed, parameter: .mute, name: "Mute", help: "Mute") { sampler.toggle(\.isMuted, of: track.id) }
            .wireable(.mute, strip: track.id, in: sampler)
        if !track.isMaster {
            switchButton("S", isOn: track.isSoloed, color: .systemYellow, parameter: .solo, name: "Solo", help: "Solo: only the soloed tracks are heard") { sampler.toggle(\.isSoloed, of: track.id) }
                .wireable(.solo, strip: track.id, in: sampler)
        }
    }

    private var pan: Binding<Double> {
        Binding { track.pan.position } set: { sampler.move(track.id, to: $0, in: -1...1) { $0.pan.position } _: { $0.pan = StereoPan($1) } }
    }

    private var volume: Binding<Double> {
        Binding { track.volume } set: { sampler.move(track.id, to: $0, in: 0...1) { $0.volume } _: { $0.volume = $1 } }
    }

    private func switchButton(_ title: String, isOn: Bool, color: NSColor, parameter: SamplerParameter, name: String, help: String,
                              toggle: @escaping () -> Void) -> some View {
        let target = SamplerTarget.parameter(parameter, strip: track.id), isMoved = !sampler.sources(moving: target).isEmpty
        return Button(action: toggle) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isOn ? AnyShapeStyle(parameter == .solo ? .black : .white) : AnyShapeStyle(.secondary))
                .frame(maxWidth: 40)
                .frame(height: 18)
                .background {
                    if isMoved {
                        SamplerMotionFill(source: .init(motion: sampler.motion, target: target), style: .lamp(on: color, off: .quaternaryLabelColor, isOn: isOn), cornerRadius: 4)
                    } else {
                        RoundedRectangle(cornerRadius: 4).fill(isOn ? AnyShapeStyle(Color(nsColor: color)) : AnyShapeStyle(.quaternary))
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(track.sample == nil && !track.isMaster)
        .help(help)
        .accessibilityLabel("\(name), \(self.title)")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    private static func text(_ volume: Double) -> String {
        guard volume > 0 else { return "−∞ dB" }
        // + 0 turns -0.0 into 0.0.
        return SamplerAmpBlock.decibels((ListeningVolume.decibels(at: volume) * 10).rounded() / 10 + 0)
    }
}
