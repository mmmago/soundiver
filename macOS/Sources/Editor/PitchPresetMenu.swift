import SwiftUI

/// The piano left of the pitch slider. With a custom pitch engine that has several presets, it's a menu to choose one; otherwise only a symbol.
struct PitchPresetMenu: View {
    @Bindable var model: AppModel

    var body: some View {
        let presets = model.usesPitchProgram ? model.pitchProgram.presets : []
        if presets.count < 2 {
            symbol
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        } else {
            let name = model.pitchProgram.preset?.name ?? "None"
            Menu {
                Picker("Pitch engine preset", selection: $model.pitchProgram.preset) {
                    ForEach(presets) { Text($0.name).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                symbol
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .background(.quaternary, in: .rect(cornerRadius: 6))
                    .contentShape(.rect(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Pitch engine preset: \(name)." + (model.settings.keepsLength ? "" : " Only used with “Keep length”, or for the speed (⌘ on the slider)."))
            .accessibilityLabel("Pitch engine preset")
            .accessibilityValue(name)
        }
    }

    private var symbol: some View { Image(systemName: "pianokeys") }
}
