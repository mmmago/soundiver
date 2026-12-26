import AppKit
import Observation

/// What the sampler's views ask of the app, in the plug-in: they're the same files, and find this in place of the app's `AppModel`. The look, the shortcuts, the presets and the effects are those
/// of the app, read where it saves them.
@MainActor @Observable
final class AppModel {
    /// Only what the sampler needs of the app's `WindowCommands`.
    @MainActor final class Window {
        weak var sampler: NSWindow?
        func showSampler() { sampler?.makeKeyAndOrderFront(nil) }
    }

    let sampler: SamplerModel
    let window = Window()
    let keys = KeyBindings(defaults: .soundiver)

    let effectiveAccentColor = RGBColor.load(forKey: "accentColor", from: .soundiver) ?? .defaultAccent
    let effectiveWaveformColor = RGBColor.load(forKey: "waveformColor", from: .soundiver) ?? .defaultWaveform
    let effectiveWaveformHighlightColor = RGBColor.load(forKey: "waveformHighlightColor", from: .soundiver) ?? .defaultWaveformHighlight
    let meterStyle = UserDefaults.soundiver.string(forKey: "meterStyle").flatMap(MeterStyle.init) ?? .classic

    let samplerPresets = SamplerPresets()
    @ObservationIgnored var samplerPresetLoading: Task<Void, Never>?
    var samplerPresetError: String?

    let effectCatalog = EffectCatalog()
    let effectPresets = EffectPresets()
    /// The chain being saved, or that something went wrong with.
    private(set) var alertedChain: EffectChain?
    var isSavingEffectPreset = false
    var newEffectPresetName = ""
    var effectError: String? { didSet { isShowingEffectError = effectError != nil } }
    var isShowingEffectError = false
    /// The main window's, for `EffectAlerts`: there is none here.
    @ObservationIgnored let effects: EffectChain? = nil

    /// `routing`: heard on the Mac's output, for AudioSuite. nil: in the DAW.
    init(routing: OutputRouting?) {
        sampler = SamplerModel(routing: routing, defaults: .soundiverPlugin, isPlugin: true)
        for chain in sampler.player.effects { chain.refused = { [effectCatalog] plugin, channels in effectCatalog.refuse(plugin, channels: channels) } }
    }

    // MARK: Sounds

    /// The first one onto the track shown, in place of its sound, the others onto the free tracks.
    func importFiles(_ files: [URL]) { sampler.load(files.map { job($0) }, to: sampler.selection) }

    func job(_ file: URL) -> SpotJob {
        var settings = AudioSettings()
        settings.sourceLayout = SourceLayout.detect(file, name: file.deletingPathExtension().lastPathComponent)
        return SpotJob(file: file, settings: settings, description: "")
    }

    // MARK: Effects

    /// At the end of the chain, with its window open.
    func addEffect(_ plugin: EffectPlugin, to chain: EffectChain) {
        Task {
            do { try await chain.add(plugin).showWindow() } catch { fail(error.localizedDescription, chain) }
        }
    }

    func promptEffectPreset(of chain: EffectChain) {
        alertedChain = chain
        newEffectPresetName = ""
        isSavingEffectPreset = true
    }

    func saveEffectPreset() {
        let name = newEffectPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let alertedChain else { return }
        do { try effectPresets.save(EffectPreset(name: name, effects: alertedChain.snapshot())) } catch { effectError = "Couldn't save “\(name)”. \(error.localizedDescription)" }
    }

    func loadEffectPreset(_ preset: EffectPreset, into chain: EffectChain) {
        Task {
            let failures = await chain.load(preset.effects)
            if !failures.isEmpty { fail(failures.joined(separator: "\n"), chain) }
        }
    }

    func deleteEffectPreset(_ preset: EffectPreset) { do { try effectPresets.delete(preset) } catch { effectError = error.localizedDescription } }

    private func fail(_ error: String, _ chain: EffectChain) {
        alertedChain = chain
        effectError = error
    }
}
