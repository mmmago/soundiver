import Foundation
import Observation

/// A place in the chain, with its plugin.
@MainActor @Observable
final class EffectSlot: Identifiable {
    let id = UUID()
    let plugin: EffectPlugin
    let processor: any EffectProcessor
    /// Changed through `EffectChain.setBypassed`, which tells the audio thread.
    var isBypassed = false
    /// Why the plugin is left out of the sound, such as channels it doesn't take.
    var problem: String?
    /// See `EffectStage.throughStereo`.
    @ObservationIgnored var throughStereo = false
    @ObservationIgnored var window: EffectWindow?

    /// Asked for once: some plugins have thousands.
    @ObservationIgnored private(set) lazy var parameters = processor.parameters

    /// In the sound.
    var isActive: Bool { !isBypassed && problem == nil }

    init(plugin: EffectPlugin, processor: any EffectProcessor) {
        self.plugin = plugin
        self.processor = processor
    }

    /// Opens the plugin's window, or brings it to the front.
    func showWindow() {
        if let window {
            window.show()
            return
        }
        Task {
            let window = await EffectWindow.make(for: self)
            guard self.window == nil else { return window.close() }
            self.window = window
            window.show()
        }
    }

    /// The chip's click: opens the window, or closes it when it's open.
    func toggleWindow() {
        if let window, window.isOpen {
            window.close()
        } else {
            showWindow()
        }
    }

    func close() {
        window?.close()
        window = nil
        processor.close()
    }
}
