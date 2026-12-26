import SwiftUI

/// The presets of the sampler, in a popover: save it as it's set, bring one back, share them. It stays open, so that several can be tried: the keys play all the same.
struct SamplerPresetsPanel: View {
    let model: AppModel
    @State private var name = ""
    @FocusState private var isNaming: Bool

    private static let rowHeight: CGFloat = 26, shownRows = 14

    private var presets: SamplerPresets { model.samplerPresets }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($isNaming)
                    .onSubmit(save)
                Button(action: save) { SamplerPill { Text(presets.existing(name) == nil ? "Save" : "Replace").frame(width: 50) } }
                    .buttonStyle(.plain)
                    .disabled(SamplerPresets.fileName(name).isEmpty)
                    .opacity(SamplerPresets.fileName(name).isEmpty ? 0.4 : 1)
                    .help("Every setting of the sampler, its effects too, without its sounds")
            }
            Divider()
            if presets.names.isEmpty {
                Text("No presets yet. Save the sampler as it's set: every track, the mixer, the effects, the modulations, the surround and the keyboard, without the sounds.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(presets.names, id: \.self) { preset in
                            SamplerPresetRow(model: model, name: preset) {
                                isNaming = false
                                name = preset
                                model.loadSamplerPreset(preset)
                            }
                            .frame(height: Self.rowHeight)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(Self.shownRows, presets.names.count)) * Self.rowHeight)
            }
            Divider()
            HStack(spacing: 8) {
                Button(action: model.importSamplerPresets) { SamplerPill { Label("Import…", systemImage: "square.and.arrow.down") } }
                    .buttonStyle(.plain)
                    .help("Add presets that were shared with you")
                Spacer(minLength: 0)
                Text("⌘Z undoes").font(.caption).foregroundStyle(.tertiary)
                    .help("A preset that is loaded replaces every setting. ⌘Z brings them back, the effects too.")
            }
        }
        .padding(12)
        .frame(width: 290)
        .onAppear {
            presets.refresh()
            name = presets.current ?? ""
        }
        // The popover gives it the keyboard: the computer's keys would write in it, not play.
        .task { isNaming = presets.names.isEmpty }
    }

    private func save() {
        guard !SamplerPresets.fileName(name).isEmpty else { return }
        model.saveSamplerPreset(as: name)
        name = presets.current ?? name
        isNaming = false
    }
}
