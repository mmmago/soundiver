import SwiftUI

/// In the sampler's top bar: "Presets", and at its left "Layout", to move its modules. Then what comes with it: the hidden ones to bring back,
/// everything as it was at first, and "Done".
struct SamplerLayoutButtons: View {
    let model: AppModel

    var body: some View {
        let sampler = model.sampler, layout = sampler.layout
        HStack(spacing: 6) {
            if sampler.player.isReceived {
                SamplerPill(fill: AnyShapeStyle(.tint)) { Text("In the DAW").foregroundStyle(.white) }
                    .help("A Host plug-in receives the sampler: it's heard there, not here")
            }
            if layout.isArranging {
                let hidden = layout.arrangement.hiddenModules
                Menu {
                    ForEach(hidden) { module in
                        Button(module.title) { if !layout.add(module, sampler.moduleState, largest: sampler.largestModules(in: model.window.sampler)) { NSSound.beep() } }
                    }
                } label: {
                    SamplerPill {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                            Text("Add")
                        }
                    }
                }
                .buttonStyle(.plain)
                .fixedSize()
                .disabled(hidden.isEmpty)
                .opacity(hidden.isEmpty ? 0.4 : 1)
                .help(hidden.isEmpty ? "Every module is shown" : "Bring back a module that is hidden")
                Button { layout.reset() } label: { SamplerPill { Text("Reset") } }
                    .buttonStyle(.plain)
                    .disabled(layout.isStandard)
                    .opacity(layout.isStandard ? 0.4 : 1)
                    .help("Every module where it was at first, and as large")
            }
            Button { sampler.arrangeModules(!layout.isArranging) } label: {
                SamplerPill(fill: layout.isArranging ? AnyShapeStyle(.tint) : nil) {
                    HStack(spacing: 4) {
                        if !layout.isArranging { Image(systemName: "rectangle.3.group").font(.system(size: 10)) }
                        Text(layout.isArranging ? "Done" : "Layout").foregroundStyle(layout.isArranging ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    }
                }
            }
            .buttonStyle(.plain)
            .help(layout.isArranging ? "Back to playing (Esc)" : "Move, swap, hide and add the modules of this window")
            SamplerPresetsButton(model: model)
        }
        .fixedSize()
        .tint(model.effectiveAccentColor.color)
    }
}
