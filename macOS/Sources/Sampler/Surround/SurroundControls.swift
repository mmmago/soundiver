import SwiftUI

/// The line of the sources selected: drawn, or one of the presets, and how they go along it. The values shown are those of the first one.
struct SurroundControls: View {
    let sampler: SamplerModel

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        let sources = sampler.selectedSources, source = sources.first.map { sampler.surround.state[$0] }
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                pill("Draw", symbol: "scribble.variable", isOn: sampler.surround.isDrawing, help: "Then drag in the room: the sources selected follow that line, from its beginning to its end") {
                    sampler.surround.isDrawing.toggle()
                }
                pill("Still", symbol: "smallcircle.filled.circle", isOn: source.map { $0.path == nil } ?? false, help: "No line: the sources selected stay where they are put (⌫)") { sampler.stopSources() }
                Spacer(minLength: 0)
                pill("Reset", symbol: "arrow.counterclockwise", help: "Back where sounds are at first") { sampler.resetSources(sampler.selectedSources) }
            }
            LazyVGrid(columns: Self.columns, spacing: 4) {
                ForEach(SurroundPreset.allCases) { preset in SurroundPresetButton(preset: preset, isOn: source?.path == .preset(preset)) { sampler.follow(preset) } }
            }
            .wireable(sampler.selectedTargets(.line), in: sampler)
            Group {
                HStack(spacing: 6) {
                    SurroundModeMenu(sampler: sampler, mode: source?.mode ?? .loop).wireable(sampler.selectedTargets(.mode), showsBar: true, in: sampler)
                    pill("Reverse", isOn: source?.isReversed ?? false, help: "From the end of the line to its beginning") { sampler.setSources(\.isReversed, to: !(source?.isReversed ?? false)) }
                        .wireable(sampler.selectedTargets(.reverse), showsBar: true, in: sampler)
                    pill("Notes", isOn: source?.startsWithNotes ?? false, help: "Starts again with each note of its track. Otherwise it goes on by itself.") {
                        sampler.setSources(\.startsWithNotes, to: !(source?.startsWithNotes ?? false))
                    }
                    .wireable(sampler.selectedTargets(.notes), showsBar: true, in: sampler)
                    pill("Spread", isOn: sampler.isSpread, help: "The sources selected follow each other along the line, evenly. Otherwise they are all together.") { sampler.toggleSpread() }
                        .disabled(sources.count < 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(!isLineSet)
            .opacity(isLineSet ? 1 : 0.4)
            knobs(source ?? SurroundSource(.mono))
        }
        .disabled(source == nil)
        .opacity(source == nil ? 0.4 : 1)
    }

    /// How it goes along its line counts. While something is being wired, it can be before there's a line.
    private var isLineSet: Bool { sampler.hasLine || sampler.isWiring }

    @ViewBuilder private func knobs(_ source: SurroundSource) -> some View {
        let first = source.path?.first ?? .init(), hasLine = isLineSet
        VStack(spacing: 10) {
            row {
                knob("Time", .seconds, Binding { SurroundSource.position(ofSeconds: source.seconds) } set: { sampler.setSources(\.seconds, to: SurroundSource.seconds(atPosition: $0)) }, in: 0...1, step: 0,
                     resetsTo: SurroundSource.position(ofSeconds: first.seconds), rest: 0, text: SurroundSource.text(ofSeconds: source.seconds), help: "From the beginning of the line to its end.")
                knob("Accel", .acceleration, value(\.acceleration, source), in: SurroundSource.accelerations, step: 0.01, text: Self.signed(source.acceleration * 100) + "%",
                     help: "To the right, slow at the beginning of the line and fast at its end. To the left, the reverse.")
                knob("Spin", .spin, value(\.spin, source), in: SurroundSource.spins, step: 0.01, resetsTo: first.spin, rest: 0,
                     text: SurroundSource.text(ofSpin: source.spin), help: "The line itself turns around its center, in turns per second.")
                knob("Start", .start, Binding { source.start } set: { move($0 - source.start) }, in: 0...1, step: 0.01, rest: 0, text: source.start.formatted(.percent.precision(.fractionLength(0))),
                     help: "How far along the line it starts. Several sources keep the distance between them.")
            }
            .disabled(!hasLine)
            .opacity(hasLine ? 1 : 0.4)
            HStack(alignment: .top, spacing: 0) {
                row {
                    knob("Size", .size, value(\.size, source), in: SurroundSource.sizes, step: 0.01, resetsTo: 1, rest: SurroundSource.sizes.lowerBound,
                         text: source.size.formatted(.percent.precision(.fractionLength(0))), help: "At 100%, the line goes from wall to wall.")
                    knob("Angle", .angle, value(\.angle, source), in: SurroundSource.angles, step: 1, text: Self.signed(source.angle) + "°", help: "Turns the line around its center.")
                }
                .disabled(!hasLine)
                .opacity(hasLine ? 1 : 0.4)
                Spacer(minLength: 0)
                let hasLFE = sampler.surround.state.format.speakers.contains(.lfe)
                VStack(alignment: .leading, spacing: 4) {
                    knob("LFE", .lfe, value(\.lfe, source), in: 0...1, step: 0.01, rest: 0, text: SurroundSource.text(ofLFE: source.lfe),
                         help: hasLFE ? "How much of the source is sent to the LFE. Its lows only, up to the frequency under it." : "These speakers don't have an LFE.")
                        .opacity(hasLFE ? 1 : 0.4)
                    // Lit once something is sent, by the knob or by what moves it. Only the slider fades, not what is laid over it to wire it.
                    let isSent = hasLFE && (source.lfe > 0 || sampler.selectedTargets(.lfe).contains { !sampler.sources(moving: $0).isEmpty })
                    PillSlider(title: "LFE Low-Pass", value: Binding { source.position(of: .lfeCutoff) } set: { sampler.setSources(\.lfeCutoff, to: SurroundSource.cutoff(atPosition: $0).rounded()) },
                               resetValue: SurroundSource.position(ofCutoff: SurroundSource.firstCutoff), text: SamplerLine.text(ofFrequency: source.lfeCutoff))
                        .frame(width: 70, height: 14)
                        .animation(.easeOut(duration: 0.2)) { $0.opacity(isSent ? 1 : 0.4) }
                        .wireable(sampler.selectedTargets(.lfeCutoff), in: sampler)
                        .help(hasLFE ? "Only the lows of the source are sent to the LFE, up to this frequency. ⌥-click or double-click to reset." : "These speakers don't have an LFE.")
                }
                .frame(width: 74, alignment: .leading)
                .disabled(!hasLFE)
            }
        }
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View { HStack(spacing: 0) { content().frame(width: 74, alignment: .leading) } }

    private func value(_ path: WritableKeyPath<SurroundSource, Double>, _ source: SurroundSource) -> Binding<Double> {
        Binding { source[keyPath: path] } set: { sampler.setSources(path, to: $0) }
    }

    /// All of them as far, around the line.
    private func move(_ distance: Double) {
        sampler.editRoom { room in
            for source in sampler.selectedSources {
                let start = room[source].start + distance
                room[source].start = start > 1 ? start - 1 : start < 0 ? start + 1 : start
            }
        }
    }

    private static func signed(_ value: Double) -> String { value.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0))) }

    private func knob(_ title: String, _ parameter: SurroundParameter, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double, resetsTo reset: Double = 0, rest: Double? = nil, text: String, help: String) -> some View {
        SamplerKnob(title, value: value, in: range, step: step, resetsTo: reset, rest: rest, text: text, help: help, isCompact: true, valueWidth: 46)
            .wireable(sampler.selectedTargets(parameter), in: sampler)
    }

    private func pill(_ title: String, symbol: String? = nil, isOn: Bool? = nil, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SamplerPill(fill: isOn == true ? AnyShapeStyle(Color(nsColor: SurroundColors.panel)) : nil) {
                HStack(spacing: 4) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 10)) }
                    Text(title)
                }
            }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityValue(isOn.map { $0 ? "On" : "Off" } ?? "")
    }
}
