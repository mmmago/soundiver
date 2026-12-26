import SwiftUI

/// A modulation: on or off, what moves what, how much, and how far. It reads only its own, so that turning its knob makes nothing else again.
struct SamplerModulationRow: View {
    let sampler: SamplerModel
    let id: UUID
    @State private var isSourceListShown = false
    @State private var isTargetListShown = false
    @State private var isHovered = false

    var body: some View {
        if let row = sampler.modulation(id) {
            let color = Color(nsColor: row.source?.color ?? .tertiaryLabelColor)
            HStack(spacing: SamplerModulationList.spacing) {
                lamp(row, color)
                source(row, color)
                target(row)
                SamplerKnob("Mult", value: Binding { row.amount } set: { amount in sampler.editModulation(id) { $0.amount = amount } }, in: SamplerModulation.amounts, step: 0.05, resetsTo: 1, rest: 1,
                            text: SamplerModulation.text(ofAmount: row.amount),
                            help: "How strong it is (\(SamplerModulation.text(ofAmount: row.amount))): at ×0, the control stays where it's set, at ×1 it goes where the source is, over that further and faster, up to the ends of the range.",
                            isBare: true)
                    .opacity(row.isOn ? 1 : 0.4)
                SamplerRangeSlider(title: "Range", range: row.range, color: row.isOn ? row.source?.color ?? .systemGray : .systemGray, isCompact: true) { range in sampler.editModulation(id) { $0.range = range } }
                    .frame(maxWidth: .infinity)
                    .opacity(row.isOn ? 1 : 0.4)
                    .help("Between which places of its travel the control goes. The two ends move together, around their middle: ⌘-drag moves only one, and ⇧-drag, or dragging between them, slides both. ⌥-click for the whole travel.")
                remove
            }
            .frame(height: 20)
            .contentShape(.rect)
            .onHover { isHovered = $0 }
            .contextMenu { menu(row) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Modulation: \(row.source.map(sampler.title(of:)) ?? "no source") to \(row.target.map(sampler.title(of:)) ?? "no destination")")
        }
    }

    /// Lit in the color of its source while it's on.
    private func lamp(_ row: SamplerModulation, _ color: Color) -> some View {
        Button { sampler.editModulation(id) { $0.isOn.toggle() } } label: {
            Circle()
                .fill(row.isOn ? AnyShapeStyle(color) : AnyShapeStyle(.clear))
                .overlay { Circle().strokeBorder(row.isOn ? AnyShapeStyle(color) : AnyShapeStyle(.secondary), lineWidth: 1) }
                .frame(width: 9, height: 9)
                .frame(width: SamplerModulationList.lampWidth, height: 20)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(row.isOn ? "On: click to turn it off" : "Off: click to turn it on")
        .accessibilityLabel("On")
        .accessibilityValue(row.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    private func source(_ row: SamplerModulation, _ color: Color) -> some View {
        choice(row.source.map(sampler.shortTitle(of:)) ?? "Source", isChosen: row.source != nil, isOn: row.isOn, isWiring: sampler.wiring == .source(id), width: SamplerModulationList.sourceWidth) {
            if sampler.wiring == .source(id) { sampler.stopWiring() } else { isSourceListShown = true }
        }
        .help(row.source.map { "Source: \(sampler.title(of: $0))" + (isNote($0).map { ". \($0)." } ?? "") } ?? "What moves the control")
        .popover(isPresented: $isSourceListShown, arrowEdge: .trailing) {
            SamplerPickPanel(groups: sampler.sourceGroups(moving: row.target), isChosen: { $0 == row.source }, shortcut: ("Click a Control", {
                isSourceListShown = false
                sampler.startWiring(for: .source(id))
            })) { source in
                isSourceListShown = false
                sampler.setSource(source, of: id)
            }
        }
    }

    private func isNote(_ source: SamplerSource) -> String? { if case .note(let source) = source { source.help } else { nil } }

    private func target(_ row: SamplerModulation) -> some View {
        choice(row.target.map(sampler.shortTitle(of:)) ?? "Dest.", isChosen: row.target != nil, isOn: row.isOn, isWiring: sampler.wiring == .target(id), width: SamplerModulationList.targetWidth) {
            if sampler.wiring == .target(id) { sampler.stopWiring() } else { isTargetListShown = true }
        }
        .help(row.target.map { "Destination: \(sampler.title(of: $0))" } ?? "The control that is moved")
        .popover(isPresented: $isTargetListShown, arrowEdge: .trailing) {
            SamplerPickPanel(groups: sampler.targetGroups(movedBy: row.source), isChosen: { $0 == row.target }, shortcut: ("Click a Control", {
                isTargetListShown = false
                sampler.startWiring(for: .target(id))
            })) { target in
                isTargetListShown = false
                sampler.editModulation(id) { $0.target = target }
            }
        }
    }

    private func choice(_ title: String, isChosen: Bool, isOn: Bool, isWiring: Bool, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(isWiring ? "Click…" : title)
                .font(.system(size: 10))
                .fontWidth(.condensed)
                .foregroundStyle(isWiring ? AnyShapeStyle(.white) : isChosen && isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 3)
                .frame(width: width, height: 18)
                .background(isWiring ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.7)), in: .rect(cornerRadius: 4))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var remove: some View {
        Button { sampler.removeModulation(id) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: SamplerModulationList.removeWidth, height: 20)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isHovered ? 1 : 0)
        .help("Remove it: the control goes back to its own setting")
        .accessibilityLabel("Remove")
    }

    @ViewBuilder private func menu(_ row: SamplerModulation) -> some View {
        Button(row.isOn ? "Turn Off" : "Turn On") { sampler.editModulation(id) { $0.isOn.toggle() } }
        Button("Reset Mult and Range") { sampler.editModulation(id) { ($0.amount, $0.range) = (1, SamplerLFO.Range()) } }
            .disabled(row.isPlain)
        Divider()
        Button("Remove") { sampler.removeModulation(id) }
    }
}
