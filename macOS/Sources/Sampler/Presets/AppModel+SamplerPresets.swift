import AppKit

/// What the presets of the sampler do. What goes wrong is said in its window (`samplerPresetError`).
extension AppModel {
    private func tryPreset(_ action: () throws -> Void) { do { try action() } catch { samplerPresetError = error.localizedDescription } }

    func saveSamplerPreset(as name: String) { tryPreset { try samplerPresets.save(sampler.preset(), as: name) } }
    func deleteSamplerPreset(_ name: String) { tryPreset { try samplerPresets.delete(name) } }
    func renameSamplerPreset(_ name: String, to new: String) { tryPreset { try samplerPresets.rename(name, to: new) } }

    /// One after the other: the plugins of the last one asked for are those that stay.
    func loadSamplerPreset(_ name: String) {
        tryPreset {
            let preset = try samplerPresets.load(name), previous = samplerPresetLoading
            samplerPresets.current = name
            samplerPresetLoading = Task {
                await previous?.value
                let failures = await sampler.load(preset)
                if !failures.isEmpty { samplerPresetError = failures.joined(separator: "\n") }
            }
        }
    }

    func importSamplerPresets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [SamplerPresets.type]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return }
        for file in panel.urls { tryPreset { _ = try samplerPresets.add(file) } }
    }

    func exportSamplerPreset(_ name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [SamplerPresets.type]
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let file = panel.url else { return }
        // The panel has asked before replacing one.
        tryPreset { try Data(contentsOf: samplerPresets.url(of: name)).write(to: file, options: .atomic) }
    }

    /// One that was opened in the Finder, or dropped on the app: added to the others and loaded in the sampler.
    func openSamplerPreset(_ file: URL) {
        guard file.isFileURL, file.pathExtension.lowercased() == SamplerPresets.fileExtension else { return }
        window.showSampler()
        tryPreset { loadSamplerPreset(try samplerPresets.add(file)) }
    }
}
